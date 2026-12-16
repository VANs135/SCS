# SCS 联机 M4 上线验证与部署手册（首版）

> 状态：M4 本地验收与首版部署方案。Windows 双端、本机大厅、真实裁判进程和本地 WSS 已实测。**2026-12-17 已在真实公网服务器完成首版部署**（临时域名 `216-144-231-134.sslip.io`，Caddy + Let's Encrypt，真实裁判进程稳定），详见 `docs/SCS联机-公网部署记录.md`；八房以上 Linux 长稳、Android 和公网弱网长稳仍未实测。未完成项见第 7 节，不能把本手册当作“全量压力验收”的证明。

## 1. 实测容量

测试环境：Windows，Godot 4.7.2 官方版；真实大厅进程 + 真实 `server/match_main.gd` 裁判；每房两名客户端经 WSS 进入；大厅与客机链路注入 75ms 单程（约 150ms 往返），用于模拟跨公网延迟。

| 场景 | 结果 | 备注 |
|---|---:|---|
| 两真实裁判 | 两客机 ready 2925ms | 端口 7960–7961 |
| 四真实裁判，10 秒 | 四客机 ready 4669ms；71 PASS | 端口 7928–7931；租约持续新鲜 |
| 四真实裁判，75ms，10 秒 | 四客机 ready 9062ms；71 PASS | 端口 7936–7939 |
| 四真实裁判，75ms，60 秒 | 四客机 ready 7840ms；71 PASS；0 次掉线 | 端口 7960–7963 |
| 六真实裁判，75ms，10 秒 | 六客机 ready 9301ms；103 PASS | 端口 7970–7975 |
| 六真实裁判，75ms，60 秒 | 六客机 ready 9305ms；103 PASS；0 次掉线 | 六裁判 pid 31536/26984/23280/34644/27096/23488 |
| 八真实裁判，75ms，10 秒 | 八客机 ready 13484ms；135 PASS；0 次掉线 | 端口 7980–7987；距 15 秒同步等待仅约 1.5 秒 |

容量判断：

- 六局同帧冷启动约 9.3 秒；`MATCH_INVITE_WAIT_MS=15000` 的同步等待仍有余量。八局约 13.5 秒，只剩约 1.5 秒余量，不能继续线性外推；八局以上未实测。
- 每局内存预算参考方案 4.1 的《罗斯托夫》2.2 Windows 专用内存中位数 **101.7 MiB**；六局粗算约 610 MiB，另加大厅、代理和文件缓存。该数字不是六进程实测 RSS，也不是 Linux 生产峰值。
- 首次上线建议按 **4 局**起步；六局可作为本地容量复验，八局只作为上限压力样本。正式上限以目标 Linux 机器压测和实际 RSS 为准。
- 所有容量结果来自 `_工作文件` 的临时探针，未纳入仓库固定测试；复验时需重新拉起真实裁判并清理残留进程。

## 2. 大厅部署形态

### 2.1 端口与 TLS

首版采用以下边界：

- 玩家只连接 **TCP 443** 上的反向代理；大厅后端只监听 `127.0.0.1`，不直接把大厅端口暴露到公网。
- 反向代理终止公网 TLS 后，以**明文 WebSocket**转发到本机大厅；`LobbyNet` 的 `plainWs` 模式只在该边界使用，默认仍绑定回环。
- 大厅证书由反向代理提供。`publicCertPath` 指向代理的 **fullchain PEM**；`publicPort` 填 443；`publicCommonName` 填公网域名。客户端仍按邀请/服务器信息里的 PEM 固定证书，不做跳过校验。
- 裁判进程的 WSS 端口段目前仍需玩家可达：`inviteHost` 必须是玩家能访问的公网地址，防火墙开放 `matchPortBase` 起的连续端口段，或另做 L4 转发。首版没有把每局裁判端口都收进同一个 443 路由。
- 不把大厅的明文后端端口写进公网 DNS 或防火墙。

### 2.2 配置示例

`config/lobby.json`：

```json
{
  "port": 7788,
  "bindHost": "127.0.0.1",
  "plainWs": true,
  "publicPort": 443,
  "publicCommonName": "scs.example.com",
  "publicCertPath": "/etc/scs/certs/fullchain.pem",
  "infoPath": "/opt/scs/data/lobby_info.json",
  "saveDir": "/opt/scs/data/saves",
  "indexPath": "/opt/scs/data/saves/lobby_index.json",
  "inviteHost": "scs.example.com",
  "enginePath": "/opt/scs/bin/godot",
  "projectPath": "/opt/scs/game",
  "matchPortBase": 7800,
  "leaseRefreshSec": 5
}
```

字段说明：

- `plainWs=true`：只允许反向代理在本机回环上以明文 WS 访问；客户端仍走公网 WSS。
- `publicCertPath`：反向代理证书链；`plainWs` 模式下缺失、为空或无法解析都会让大厅拒绝启动，避免发出客户端无法固定的坏证书。
- `inviteHost`：写进裁判邀请的玩家可达地址。若用域名，必须能解析到开放裁判端口的主机。
- `enginePath`：无界面 Godot 可执行文件。Linux 专用服务器导出后使用该二进制；Windows 本地测试使用 GUI 可执行文件，console 包装器可能只返回包装器 PID。
- `matchPortBase`：裁判端口起点；需要从该端口起预留足够连续端口。

### 2.3 Caddy

```caddyfile
scs.example.com {
    reverse_proxy 127.0.0.1:7788
}
```

Caddy 负责 443 和公网证书；`LobbyNet` 在本机接受明文 WebSocket。Caddy 的 fullchain 路径必须与 `publicCertPath` 一致。改证书或域名后要重启大厅并重新生成 `lobby_info.json`；发布客户端时把 `host`（取 `commonName`）与 `port`、`certPem`、`commonName` 写入 `data/net/default_lobby.json`，内置一键连接才会切到新入口。

### 2.4 systemd

```ini
[Unit]
Description=SCS lobby
After=network-online.target
Wants=network-online.target

[Service]
User=scs
Group=scs
WorkingDirectory=/opt/scs
ExecStart=/opt/scs/bin/godot --headless --path /opt/scs/game --script res://server/lobby_main.gd -- --config=/opt/scs/config/lobby.json
Restart=always
RestartSec=5
NoNewPrivileges=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
```

启动检查：

```text
systemctl daemon-reload
systemctl enable --now scs-lobby
journalctl -u scs-lobby -f
```

日志出现 `LOBBY_READY {"port":443,"listenPort":7788}` 只表示大厅入口已建立，不代表还能开新局。还要确认 `enginePath` 可执行、裁判端口段有空闲、数据盘可写。

## 3. 上线前检查

1. **大厅入口**：本机 `lobby_info.json` 中的 `port` 是 443、`commonName` 是公网域名、`certPem` 是代理证书；客户端能以域名连接并完成 `lobby_hello`。
2. **房间创建**：公开房和私房各建一间；第三位访客看不到私房；重复 `lobby_start` 不产生第二个裁判。
3. **裁判端口**：从 `inviteHost:matchPortBase` 起的端口对玩家可达；只开 443 时不能开局，必须在防火墙上补开端口段或补 L4 转发。
4. **存档目录**：`saveDir` 与 `indexPath` 位于持久盘，目录权限只给服务账号；先做一次写盘、读取和剩余空间检查。
5. **备份**：复制整个 `saveDir` 到独立目录，不只复制 `lobby_index.json`。每局目录还含检查点、日志、锁、租约和邀请文件。
6. **版本内容**：两端和裁判使用同一构建与同一内容清单；旧局恢复需要保留旧包，缺包时必须明确拒绝而不是静默换包。
7. **Android**：当前没有实测；在本机没有 `adb`、项目也没有 Android 导出预设的情况下，不上线 Android 房主或加入承诺。
8. **公网 TLS**：当前只有本地 WSS 75ms 单程和本地明文代理入口测试，真实公网证书、Caddy、运营商网络抖动尚未验收。

## 4. 兼容清单

| 作品 / 剧本 | 联机状态 | 依据 / 剩余项 |
|---|---|---|
| 罗斯托夫 2.2 | 首版验收剧本 | `test_net_full_scenario.gd` 113 PASS、`test_net_full_ops.gd` 120 PASS；四回合、战斗、撤退、推进、终局与恢复已覆盖 |
| AFB 5.0 | 部分验收 | `test_net_setup.gd` 18 PASS、`test_net_board_setup.gd` 11 PASS；初设入口已通，全剧本和所有待选窗未完成 |
| INS 5.x | 已联机验收（12/16） | 12 剧本完成会话整局、真实大厅双端 UI/热重连与终局自动结算窗；规则仍在修，改动后需重跑受影响剧本 |
| FJ 5.1–5.3 | 已联机验收（12/16） | `NetCaps` 放行 5.1–5.3；空降/防空/专规/工兵与双端 UI 均有测试；`localOnly` 保持 `false` |
| Windows 双端 | 已验收 | 直连、真实裁判、八房本地容量、备份恢复 |
| Linux 大厅 / 裁判 | 首版公网部署已跑通 | 2 GB Ubuntu 24.04 上 Caddy + Let's Encrypt + systemd + 真实裁判进程通过自检；八房 Linux 长稳与 RSS 未测 |
| Android | 未验收 | 无导出预设、无 `adb`；加入、后台切换、锁屏、网络切换待测 |

协议与数据兼容：

- 通信协议版本为 1；邀请和内容清单使用版本化字段。
- 建房绑定内容摘要；旧局包版本不符时 `PACK_MISMATCH`，不能用新包覆盖恢复。
- 新版本先停止接新局；旧局继续用旧构建和旧包，直到封存或迁移完成。

## 5. 备份与回滚

### 5.1 备份

```text
systemctl stop scs-lobby
# 确认没有残留 match_main
ps -ef | grep 'server/match_main.gd'
tar -czf /backup/scs-$(date +%Y%m%d-%H%M%S).tgz \
  /opt/scs/config /opt/scs/data/saves /etc/scs/certs
systemctl start scs-lobby
```

停止大厅前先让活动局完成当前保存；`lobby_index` 每 2 秒落盘，裁判每 5 秒刷新租约。不要在仍有裁判写盘时复制 `saveDir`。

### 5.2 回滚

1. 停止接新局，记录当前构建提交、内容摘要、配置版本和仍活动的 `matchId`。
2. 等双方回执和检查点完成；停止大厅，确认没有残留裁判进程。
3. 把当前 `saveDir`、config、证书和构建目录另存，不覆盖原备份。
4. 切回上一版构建与配置，保留同一个 `saveDir`；重启大厅。
5. 看 `LOBBY_RESTORE` 与 `LOBBY_READY`，用原席位凭证重新连接；检查 `resumeToken`、`seq`、阶段和待选项。
6. 若旧包缺失，必须停在 `PACK_MISMATCH`，给出所需版本；不能换新包继续。
7. 回滚后用同一 `commandId` 重发一条旧命令，确认命中回执而不是重复结算。

禁止在运行中的大厅上直接覆盖 `lobby_index.json` 或某局 `checkpoint.json`；不要删除 `store.lock` 来“修复”占用。

## 6. 本轮已执行的测试

| 测试 | 结果 |
|---|---:|
| `test_net_lobby_plain.gd`（反向代理明文入口） | 8 PASS |
| `test_net_lobby.gd`（默认 TLS 大厅） | 45 PASS |
| `test_net_lobby_service.gd` | 99 PASS |
| `test_net_lobby_match_lease.gd` | 10 PASS |
| `test_net_match_lease.gd` | 12 PASS |
| `test_net_match_store_lock.gd` | 10 PASS |
| 四真实裁判 / 75ms / 60 秒 | 71 PASS，0 掉线 |
| 六真实裁判 / 75ms / 10 秒 | 103 PASS，ready 9301ms |
| 六真实裁判 / 75ms / 60 秒 | 103 PASS，ready 9305ms，0 掉线 |
| 八真实裁判 / 75ms / 10 秒 | 135 PASS，ready 13484ms，0 掉线 |

## 7. 未完成与上线门槛

- 真实公网 Caddy + 证书：**2026-12-17 已用临时域名 `216-144-231-134.sslip.io` 实测**（服务器本机 WSS 握手 `101`、完整大厅建房/入席/准备/开局与裁判进程稳定，外部 8 节点 443 均连通）；正式域名与长期证书续期仍需替换验证。
- 裁判端口段仍需对玩家开放；如果要求“玩家只连 443”，当前实现的每局独立端口不满足，需要另做多局路由或 L4 层方案。
- 八房以上、小时级长稳、Linux RSS 未测；八房已接近 15 秒同步等待上限，不能把 Windows 八房结果当作 Linux 正式容量。
- Android 未验证；没有导出预设和 `adb` 前不开放移动端。
- 国内到当前加拿大节点的跨境线路可能有高延迟/丢包（12/17 上海侧实测约 255ms、ICMP 25% 丢包），正式面向国内玩家前建议评估更近节点或中转。
- 盘面待选窗真实鼠标点击回归已由 `tests/test_net_ui_clicks.gd` 与 FJ/INS 双端 UI 测试覆盖；新增 UI 改动后仍需回归。

上线前至少满足：公网 TLS 实测、裁判端口可达、Linux 目标机容量实测、备份恢复演练、兼容作品清单冻结。任何一项不满足，只能作为本地/小范围试用，不能宣称 M4 已完成。

逐剧本验收标准与排期见 `docs/SCS联机-待办清单.md`。

## 8. 首次部署（Linux 服务器）

### 8.1 主机与依赖

- Ubuntu 22.04/24.04，2 核 4 GB 起步；计划 8 房时按 4 核 8 GB 准备，单房 RSS 需在目标机实测。
- 开放端口：`80/tcp`（证书续期）、`443/tcp`（大厅）、`7800–7899/tcp`（裁判，按 `matchPortBase` 预留）。大厅后端 `7788` 只绑 `127.0.0.1`。
- 域名 A 记录指向服务器；`inviteHost` 与 `publicCommonName` 都用该域名。

```bash
sudo apt update
sudo apt install -y unzip curl ufw libfontconfig1
# 若 godot --version 报缺库，再补 ALSA 运行库（24.04 为 libasound2t64）
sudo adduser --system --group --home /opt/scs scs

# Godot 版本必须与客户端一致
sudo mkdir -p /opt/scs/bin
curl -L -o /tmp/godot.zip \
  https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip
sudo unzip -o /tmp/godot.zip -d /opt/scs/bin
sudo mv /opt/scs/bin/Godot_v4.7.2-stable_linux.x86_64 /opt/scs/bin/godot
sudo chmod +x /opt/scs/bin/godot
/opt/scs/bin/godot --version
```

仓库已提供 `deploy/` 自动化与模板（`install_linux.sh`、`package_server_bundle.ps1`、`lobby.json.template`、`Caddyfile.template`、`scs-lobby.service`、`renew-hook-scs.sh`、`backup_scs.sh`、`verify_install.sh`），执行步骤见 `deploy/README.md`；以下仍保留手工步骤与字段说明以便核对/排障。

### 8.2 代码同步

在 Windows 仓库根目录按提交打包，只带版本库内容，不带 `.godot`、`_工作文件` 和本机缓存：

```powershell
git archive --format=zip -o _工作文件\scs-src.zip HEAD
scp _工作文件\scs-src.zip root@scs.example.com:/tmp/
```

```bash
sudo mkdir -p /opt/scs/game
sudo unzip -o /tmp/scs-src.zip -d /opt/scs/game
sudo chown -R scs:scs /opt/scs
```

### 8.3 证书

用 certbot 单独签发，复制到 `/etc/scs/certs`，Caddy 与大厅读同一份。先按 8.4 安装 Caddy（安装后执行 `systemctl stop caddy`，避免占用 80），确保 `caddy` 组存在，否则下面的 `-g caddy` 会失败：

```bash
sudo apt install -y certbot
sudo certbot certonly --standalone -d scs.example.com \
  --agree-tos -m admin@example.com -n
sudo mkdir -p /etc/scs/certs
sudo install -m 644 /etc/letsencrypt/live/scs.example.com/fullchain.pem /etc/scs/certs/fullchain.pem
sudo install -m 640 -g caddy /etc/letsencrypt/live/scs.example.com/privkey.pem /etc/scs/certs/privkey.pem
```

续期钩子 `/etc/letsencrypt/renewal-hooks/deploy/scs.sh`：

```bash
#!/bin/sh
install -m 644 /etc/letsencrypt/live/scs.example.com/fullchain.pem /etc/scs/certs/fullchain.pem
install -m 640 -g caddy /etc/letsencrypt/live/scs.example.com/privkey.pem /etc/scs/certs/privkey.pem
systemctl reload caddy
systemctl restart scs-lobby
```

`certbot renew` 需加 `--pre-hook "systemctl stop caddy"`、`--post-hook "systemctl start caddy"`（或改用 webroot），否则 80 端口被 Caddy 占用。续期后必须重启大厅：`lobby_info.json` 内嵌证书 PEM，不重启客户端仍固定旧证书。

### 8.4 Caddy

```bash
sudo apt install -y debian-keyring debian-archive-keyring apt-transport-https
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' \
  | sudo gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' \
  | sudo tee /etc/apt/sources.list.d/caddy-stable.list
sudo apt update && sudo apt install -y caddy
```

配置写入 `/etc/caddy/Caddyfile`；证书就位后再 `systemctl start caddy`。

```caddyfile
scs.example.com {
    tls /etc/scs/certs/fullchain.pem /etc/scs/certs/privkey.pem
    reverse_proxy 127.0.0.1:7788
}
```

大厅配置按 2.2 节，`publicCertPath` 填 `/etc/scs/certs/fullchain.pem`，`matchPortBase` 填 `7800`。

### 8.5 启动与自检

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now scs-lobby
journalctl -u scs-lobby -f
```

看到 `LOBBY_READY {"port":443,"listenPort":7788}` 后逐项检查：

```bash
ss -ltnp | grep -E ':(7788|7800)\b'
curl -sS -o /dev/null -w '%{http_code}\n' https://scs.example.com/
sudo ufw allow 80/tcp && sudo ufw allow 443/tcp && sudo ufw allow 7800:7899/tcp
```

- 返回 400/426：TLS 与转发正常（WebSocket 端点不接受普通 GET）。
- 502/超时：Caddy 没连上 `127.0.0.1:7788`，先看大厅日志。
- 把生成的 `lobby_info.json` 加上 `"host": "<公网域名>"` 后写入客户端 `data/net/default_lobby.json` 并随版本发布；玩家在“联机大厅”点“连接服务器”即可自动连接。需要手动指定服务器时仍可在“服务器大厅”导入 `lobby_info.json` 或填写域名、443 与证书 PEM。

建一间测试房，双方入席并走完一个回合，确认 `inviteHost:7800` 可连、裁判端口出现在 `ss` 输出中。

### 8.6 升级、容量与监控

- 升级按“停新局 → 等活动局收尾 → 停大厅 → 清孤儿裁判 → 换目录 → 启动”执行；换代码会改变内容摘要，在途局会 `PACK_MISMATCH`，需先封存或回滚旧构建恢复。
- `match_main` 已改为监视大厅存活（`scripts/net/process_alive.gd`），大厅停服后约 1–2 秒内自行退出；停服后仍建议 `pgrep -af match_main` 复核一遍再备份。
- 首台服务器按 4 房放量；八房在 Windows 上 ready 已 13.5 秒，逼近 15 秒等待上限，Linux 必须重测。
- 监控：`journalctl -u scs-lobby`、`df -h /opt/scs/data`（长局单局日志可达 9 MB 量级）、每局进程 RSS。

## 9. UI / PVE 改动与联机的边界

内容摘要只覆盖：`data/works/<work>`、`scripts/works/<work>`、`data/series`、`scripts/core/*.gd`、`data/catalog/works.json`、`scripts/works/work_profile.gd`。图片、音频、字体和 `.uid` 不入摘要。

| 改动位置 | 进入内容摘要 | 对在途局 | 对联机运行 |
|---|---|---|---|
| `scripts/ui/*`、`app.gd` 视图/待选窗 | 否 | 无影响 | 可能影响命令提交 |
| `scripts/ai/*`（PVE AI） | 否 | 无影响 | 联机不实例化 AI，无影响 |
| `scripts/core/*` | 是，全部 | 所有局 `PACK_MISMATCH` | 可能改变协议语义 |
| `data/works/<work>`、`scripts/works/<work>` | 是，按作品 | 该作品在途局作废 | 该作品规则变化 |
| `data/series`、`works.json`、`work_profile.gd` | 是，公共 | 所有局作废 | 所有作品 |

三条硬约束：

1. `scripts/app.gd` 的 `_net_submit(...)` 调用点是客机唯一命令出口（空降拆分、空袭、初设放置/确认、结束阶段、移动、战斗、炮击）；UI 改版只能改触发它的界面，不能改命令名和负载字段。改完跑 `test_net_board.gd`、`test_net_board_setup.gd`、`test_net_board_move.gd`、`test_net_full_ops.gd`。
2. 客机界面只能读服务端下发的视图镜像，不能在本地直接改 `state` 做“乐观更新”；否则会与裁判快照和 `seq` 冲突。
3. 为 UI 显示或 AI 判断在 `scripts/core/game_state.gd` 加字段/方法，等于改联机包：所有在途局作废，必须与联机线同批复跑 `test_net_accept_rostov.gd`、`test_net_accept_afb.gd`。

因此 UI 与 PVE AI 可以在独立分支并行开发，合并前跑联机回归子集即可；真正的冲突面是 `scripts/core`、作品数据与 `app.gd` 的命令出口，不是渲染和 AI 决策本身。
