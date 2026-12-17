# SCS 联机公网部署记录（首版）

> 部署日期：2026-12-16 晚—2026-12-17（UTC+8）。本记录只描述这台实际服务器的状态；正式域名到位后按同一套脚本替换并重签证书。

## 1. 现网信息

| 项 | 值 |
|---|---|
| 服务器 | `root@216.144.231.134`，SSH 端口 `18820`，hostname `ca`，Ubuntu 24.04.5 LTS，2 GB 内存，19 GB 根盘 |
| 公网入口 | `216-144-231-134.sslip.io`（临时域名，A 记录指向服务器；正式域名待替换） |
| 证书 | Let's Encrypt，`/etc/letsencrypt/live/216-144-231-134.sslip.io/`，同步到 `/etc/scs/certs/`；占位邮箱 `admin@216-144-231-134.sslip.io` |
| 部署版本 | `main` @ `175079e`（含 INS 1.15 工兵渡口/架桥/爆桥与初设指定渡口联机适配；公网大厅/裁判与最新客户端同版） |
| 运行服务 | `scs-lobby.service`（Godot 4.7.2 headless，`127.0.0.1:7788`）、`caddy`（`0.0.0.0:80/443`） |
| 应用目录 | `/opt/scs/game`、`/opt/scs/bin/godot`、`/opt/scs/config/lobby.json`、`/opt/scs/data/saves` |
| 玩家信息 | `/opt/scs/data/lobby_info.json`；本机副本 `_工作文件/公网大厅_lobby_info_216-144-231-134.sslip.io.json` |
| 防火墙 | ufw：`18820/tcp`（SSH）、`80/tcp`、`443/tcp`、`7800:7899/tcp`（裁判） |

说明：`/opt/scs/data/lobby_info.json` 含大厅端口 `443`、`commonName=216-144-231-134.sslip.io` 与证书 PEM，**不包含主机名**；客户端已内置一份补上 `host` 字段的 `data/net/default_lobby.json`，启动即自动填好地址、端口与证书，玩家在“联机大厅”点右上角“连接服务器”即可直连。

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

1. 游戏内进入“多人游戏 → 联机大厅”。
2. 点右上角“连接服务器”：自动使用内置公网大厅配置（`data/net/default_lobby.json`）开始 TLS/WSS 连接并进入“服务器大厅”页；已连同一大厅时只刷新公开房列表，不重复握手。
3. 上海到加拿大东部线路丢包较重，连接可能等待较久：等待超过 3 秒会显示秒数，单次最长 60 秒；握手失败或超时会自动重试，最多 3 次；点“断开”可随时停止。2026-12-17 本机实测公网连接成功约需 20 秒。
4. 需要手动改地址/证书时，可在“服务器大厅”左侧选“内置官方服务器”或“读取本机大厅”，再点“连接大厅”；手动连接不自动重试。
5. 连接后创建房间/加入公开房或输入六位房号；进入等待室后由房主选择作品、剧本与阵营，双方准备后开局。
6. 裁判连接使用 `216-144-231-134.sslip.io:7800` 起端口段，需保证玩家侧 `7800–7899/tcp` 出站可达。

## 5. 运维速查

```bash
systemctl status scs-lobby caddy
journalctl -u scs-lobby -n 50 --no-pager
/opt/scs/bin/scs-verify 216-144-231-134.sslip.io
systemctl stop scs-lobby       # 停新局/等活动局收尾后：确认无 match_main，再备份
/opt/scs/bin/scs-backup
```

- 更换正式域名：重新跑 `deploy/install_linux.sh`（或改 `lobby.json` 的 `publicCommonName/inviteHost`、Caddyfile 并重签证书），重启后把新服务器的 `host`、`port`、`certPem`、`commonName` 写入 `data/net/default_lobby.json` 并随客户端提交；旧的 `lobby_info.json` 仍可用于服务器大厅手动导入。
- 升级代码会改变内容摘要，在途旧局会 `PACK_MISMATCH`；先等活动局收尾并留存旧构建/旧包。

## 6. 部署脚本复查修复（12/17）

- `deploy/install_linux.sh`：ufw 放行提前到 certbot 证书校验之前；不再无条件追加 `OpenSSH`（22）规则；升级前先停旧大厅、备份 `/opt/scs/game.prev`，替换后任一步失败自动回滚并重启原大厅；自检失败不再被 `|| true` 吞掉；Godot 可执行文件匹配排除 `*.sha256`；校验 `MATCH_PORT_END` 范围。
- `deploy/verify_install.sh`：WebSocket 握手返回值不是 `101`（除连接失败外）也判为 `FAIL`，不再只打印 `WARN`；后端监听改为精确检查 `127.0.0.1:7788`，避免公网直绑被误判为正常。
- 现网已删除多余的 ufw `OpenSSH`（22）规则，只保留 `18820/tcp`、`80/tcp`、`443/tcp`、`7800:7899/tcp`；用新版脚本完成一次现网升级，`scs-verify` 全部 `OK`，`/etc/scs/certs` 与 `lobby_info.json` 字段正常，无测试局或裁判残留。
- 客户端默认大厅一键连接（12/17）：
  - 新增 `data/net/default_lobby.json`（由本机副本补上 `host`）；`scripts/ui/home.gd` 启动时载入为“内置官方服务器”，无主机名时回退用 `commonName`。
  - 联机大厅右上角按钮改为“连接服务器”，点击后自动连内置大厅并切到服务器大厅页；服务器大厅显示连接中/失败状态、等待秒数，60 秒超时，失败自动重试最多 3 次，成功后清理重试状态。
  - 修复连接开始后 `_process` 未重新开启导致客户端不 poll 握手的回归；新增 `tests/test_net_default_lobby.gd` 覆盖一键连接、自动 hello/公开房、重复点击、自动重试。
  - 2026-12-17 上海本机公网实测：连接成功耗时约 19.6 秒，拿到 `公开房 0 个`，同线路短时 TCP 443 仍有间歇丢包；自动重试用于覆盖该波动。
  - 12/17 已将 `cbdca94` 重新部署到现网，服务器 `/opt/scs/game` 与客户端代码一致（含移动阶段修复与内置默认大厅）；`scs-verify` 全部 OK，`lobby_info.json` 保持原证书与 443 配置。

## 7. 12/17 升级 INS 工兵联机版本

- 代码提交 `175079e` 打包为 `scs-src-175079e.zip`（43.15 MB），上传并执行 `install_linux.sh` 升级；升级前确认无 `server/match_main.gd` 裁判进程，旧大厅停止时 `lobby_index.json` 中仅有一间等待中的房间（无活动局），重启后大厅日志 `LOBBY_RESTORE {"rooms":1}` 恢复。
- 升级后 `/opt/scs/game/scripts/net/protocol.gd` 的 `ENGINEER_KINDS` 已包含 `ferry/setup_ferry/ferry_down/bridge`；`scs-lobby`、`caddy` 均 active，`/opt/scs/bin/scs-verify 216-144-231-134.sslip.io` 四项全部 OK，无残留裁判进程。
- 同版客户端安装包：`_工作文件/发布/SCS-PC.exe`（157,775,568 字节，文件/产品版本 1.0.2.0）与 `_工作文件/发布/SCS-Android.apk`（87,037,597 字节，versionName 1.0.2 / versionCode 3，签名校验通过，assets 内含本轮联机代码）；两者沿用内置官方大厅配置 `216-144-231-134.sslip.io:443`，可直接覆盖安装旧版。

## 8. 12/17 修复“工程运行 ↔ 安装包”必现版本不同

- 现象：桌面快捷方式直接用 Godot 跑工程（`--path E:\Project_SCS\SCS`），与安卓安装包在大厅/直连都报“作品版本不同”，但两端参与摘要的 101 个文件字节完全一致。
- 根因：`scripts/net/content_manifest.gd` 的 `engine` 字段直接取 `Engine.get_version_info()["string"]`。工程运行拿到 `4.7.2-stable (official)`，导出包是 `4.7.2.stable.official.<hash>`，字符串天然不同 → 摘要必然不同 → `PACK_MISMATCH`。此前“PC exe + APK”能联机，是因为两端同为导出包、字符串恰好一致。
- 修复：新增 `_engine_tag()`，摘要里只写 `主.次.补丁`（如 `4.7.2`），不再参与构建形态差异。摘要口径其余字段（`protocol`/`saveFormat`/`workId`/`scenarioId`/`files`）不变。
- 新口径摘要（`files` 数）：AFB 5.0 `329f74d3…`（28）、INS 5.4 `0a984721…`（47）、INS 5.7 `a06c0f52…`（47）、FJ 5.1 `46860ad4…`（37）、罗斯托夫 2.1 `54e92154…`（25）。
- 验证：用 Python 独立复刻 `Proto.canonical` + SHA-256，对**工程目录**与**APK assets** 分别计算 AFB 5.0 / INS 5.4 / INS 5.7 / FJ 5.1，四组摘要完全相等（文件集合一致，engine 已与构建形态无关）。导出预设两端 `script_export_mode=0`（脚本按原文导出），因此工程、PC exe、APK 三方同口径。
- 改口径会让所有旧房间与在途存档摘要失效：服务器 `lobby_index.json` 中的旧等待房需作废重建，服务器与客户端必须同批升级。

- 落地：服务器已升级到 `a6dcf6b`（升级前备份 `/opt/scs/data/saves_old_digest_20261217_0922.tar.gz`，旧索引存为 `lobby_index.old-digest.json`，两间旧口径测试局与两个残留裁判进程已清掉，重启后 `LOBBY_RESTORE {"rooms":0}`，`scs-verify` 四项 OK）。同批安装包：`SCS-PC.exe`（157,776,048 字节，1.0.3.0）与 `SCS-Android.apk`（87,037,597 字节，versionName 1.0.3 / versionCode 4，签名校验通过）。
- 回归：`test_net_manifest` 9/0、`test_net_pack_mismatch` 9/0、`test_net_lobby_service` 128/0。

## 9. 12/17 修复“离房后重进显示两席已满”

- 现象：进房后离开，再用同一房号加入，提示“两席已满，后来者不能顶替”，房号从此不可用。
- 根因：客席退出（关游戏、切后台被杀、断网）时大厅把该席标成离线但**席位仍占着**，`join_room` 只认“席位为空”，于是离线残留的客席把房号永久占满；房主也因此凑不齐在线两席，开不了局。
- 修复（只动联机层，规则未改）：
  - `join_room`：无空席时，若客席存在但 `online=false`，允许顶替并重建该席（换新凭证、rev+1、清双方准备），回包带 `tookOver`；房主席不顶替，避免房主身份被抢。
  - 新增 `kick_guest` + `lobby_kick`：房主在等待室可清空对手席，对手换机或卡在旧客户端时不必重开房；等待室房主侧多一个“清空对手席”按钮。
  - 新增 `expire_idle`：大厅每 30 秒扫一次，两席都离线且静默超 10 分钟（或无论在线与否静默超 60 分钟）就关房、释放房号并结束该房裁判进程，避免僵尸房占房号与 7800+ 端口。
  - 客户端 `room_info` 轮询带上席位凭证，大厅据此续在线标记（此前连接迁移或大厅重启后席位会一直停在旧状态）。
- 回归：新增 `tests/test_net_lobby_rejoin.gd`（23 断言，覆盖正常离席重进、离线席顶替、在线席拒抢、房主清席、客席无权清人、僵尸房回收）；`test_net_lobby_service` 128/0、`test_net_lobby_multi` 14/0、`test_net_server_ui` 0 失败。
- 落地：服务器已升级到 `b99ecfe`（`scs-verify` 四项 OK，`LOBBY_RESTORE {"rooms":1}` 恢复用户那间两席都离线的旧局；该局静默 10 分钟后由 `expire_idle` 自动关房并结束裁判进程）。同批安装包：`SCS-PC.exe`（157,780,368 字节，1.0.4.0）与 `SCS-Android.apk`（87,041,693 字节，versionName 1.0.4 / versionCode 5，签名仍为 `9fe38659…`，可直接覆盖安装）；APK 内 `lobby_service.gd` / `lobby_net.gd` / `home.gd` 与工程字节一致。
- 使用：等待室房主侧新增“清空对手席”，对手换机或卡在旧客户端时直接清席给新房号；客席掉线（`online=false`）时后来者可直接顶替该席，不需房主操作。

## 10. 12/17 修复“工程运行 ↔ 服务器裁判”作品版本不同（行尾口径）

- 现象：大厅已经能进（客户端摘要一致），点“开局并启动裁判”后进对局时报“裁判邀请无法加入：作品版本不同：本机与房主的作品/剧本/规则文件不一致”。
- 定位：分别用同一探针在工程和服务器（`/opt/scs/game`）算摘要，文件数相同、engine 相同，但摘要不同。逐文件比对 25 个参与摘要的文件：9 个文件原始 SHA-256 不同、**去掉 CR 后全部相同**，`norm_diff = 0`。即 Windows 工作树是 CRLF，`git archive` 打到 Linux 服务器是 LF，内容一字不差但字节不同。
- 修复：`content_manifest.gd` 新增 `_normalize_newlines()`，算哈希前只在字节层把 `CR+LF` 收成 `LF`（不解码文本，孤立 CR 与二进制原样保留）。之后工程、PC exe、APK、服务器四者同口径。
- 新口径摘要：AFB 5.0 `d3f518d0…`、INS 5.4 `549d946a…`、FJ 5.1 `1dd07312…`。
- 回归：`test_net_manifest` 9/0、`test_net_pack_mismatch` 9/0，新增 `tests/test_net_manifest_eol.gd` 5/0（CRLF 归一、LF 原样、孤立 CR 保留、空字节、混合行尾）。
- 影响：摘要再次变更，旧房间与在途存档需重建，服务器与客户端必须同批升级。
- 落地：服务器已升级到 `5715ca1` 并清理旧口径房间（索引备份 `lobby_index.pre-eol-*.json`，`LOBBY_RESTORE {"rooms":0}`，`scs-verify` 四项 OK）。部署首次自检曾误报 7788 未监听，原因是新版首次启动要先跑资源导入、`LOBBY_READY` 延后约 15 秒，属启动时序，不是故障。
- 同口径核对：在服务器上跑同一探针，AFB 5.0 `d3f518d0…`、INS 5.4 `549d946a…`、FJ 5.1 `1dd07312…`，与工程完全相等。
- 同批安装包：`SCS-PC.exe`（1.0.5.0）与 `SCS-Android.apk`（versionName 1.0.5 / versionCode 6，签名 `9fe38659…` 不变，可覆盖安装）；APK 内 `content_manifest.gd` 与工程字节一致，含 `_normalize_newlines`。

## 11. 12/17 空降标记双端可见、死单位残留与丢包自愈

- FJ 空降标记（用户实测“对手看不见伞降/机降占位”）：`airdrop_net.gd` 的 `_view_fj` 对手分支原来把 `wrecks/heads/orders/queue` 全给空，客机画不出占位标记。改为按 `ORDER_PUBLIC_KEYS`（uid/hex/mode/landed/gone/aborted/reduced）投影公开订单，`wrecks`/`heads` 深拷贝透传；预算、余量、待选、计划细节仍只留在规划方。炮击前阶段的 `airSupport` 分支保持不给对手订单。
- 战斗后客机残留：`view_mirror.gd` 对被消灭单位原来只置 `eliminated`，hex/moved/attacked/defended/mp_spent 留旧值，客机会拿死单位继续算 ZOC、堆叠与“本回合已行动”。现在同时清 `hex=""`、`moved/attacked/defended=false`、`mp_spent=0.0`。
- 真实弱网丢包：`client_session.gd` 新增看门狗（`last_msg_msec`、`WATCHDOG_IDLE_MSEC=4000`、`WATCHDOG_RESYNC_MSEC=8000`，`watchdog(now)` 由 `app.gd` 的 `_net_poll()` 每帧驱动）。连接活着但 4 秒无来信自动补一次全量 `resync`；收到 `ERR_STALE_SEQ` 立刻补同步。自动补同步的 welcome 不改写 `last_error`/`last_result`（`_keep_result_on_welcome` + `_send_depth`），玩家仍能看到“序号过期”这条拒绝提示。
- 状态栏可诊断性：有待选时直接写“待你选择：战斗减损 · soviet”/“等待对手：…”，守方一眼能分辨“没收到”与“收到但被挡住”。
- 回归：新增 `tests/test_net_ui_sync.gd`（44 断言：守方战斗减损拿到交互、双端同一张战果卡、答完收束后客机位置/阶段/回合与裁判一致、FJ 空降占位双端可见、FJ 防空窗按席位开合）与 `tests/test_net_watchdog.gd`（12 断言：丢包不误探、空闲补同步、STALE_SEQ 自愈并保留提示）。`test_net_fj_airdrop`、`test_net_fj_rules`、`test_net_ui_clicks`、`test_net_ui_updates`、`test_net_fj_full_wave`、`test_net_fj_ui_rules_cross_process`（84/0）、`test_net_ins_dz_place`、`test_net_manifest`、`test_net_pack_mismatch`、`test_net_manifest_eol` 全部通过。
- 口径：作品摘要未变（未改 `data/works`），AFB 5.0 `d3f518d0…`、INS 5.4 `549d946a…`、FJ 5.1 `1dd07312…` 与服务器一致。
- 落地：服务器已升级到 `7ff2b5c`（`scs-verify` 四项 OK，`LOBBY_RESTORE {"rooms":4}`）。同批安装包：`SCS-PC.exe`（1.0.6.0）与 `SCS-Android.apk`（versionName 1.0.6 / versionCode 7，签名 `9fe38659…` 不变，可覆盖安装）。


## 12. 12/17 大厅四点整改（重复连接按钮 / 直连连不上 / 空房不关 / 离房进不去）

- 重复连接按钮：`home.gd` 的 `_render_lobby()` 左侧 `LobbyReconnectBtn` 与右侧 86×24“刷新”小按钮功能重叠。左侧按钮改成三态（未连接且无错误“连接服务器”、`lobby_connect_ms>0` 未连上“连接中…”且点击不重复发起、有错误“重新连接”、已连接“刷新大厅”，宽 116→136），删掉右侧那个；`close_btn`（断开）右移避开。
- 直连连不上（真根因，非防火墙）：菜单封面加载完后 `_process` 会把 `set_process(false)`，而 `net_host.poll()`/`net_guest.poll()` 只在 `_process` 里跑。大厅连接处早有“开始连接必须重新打开”的注释与 `set_process(true)`，直连的 `_create_direct_host()`/`_join_direct()` 漏了 —— 房主不 poll，客机的 TLS/WS 握手永远推不动，表现为“粘贴邀请一直连不上”。两处补 `set_process(true)`；`test_net_home_direct` 改成不再手动 poll、只等菜单自己驱动，并加“建房/加入后菜单轮询已打开”断言锁死。
- 直连可用性：`_default_lan_host()` 改为 `_lan_candidates()`，排掉 172.16–172.31（WSL/Hyper-V）与 169.254，家用网段优先；多网卡时直连页出现“换地址”按钮，循环切换并（已建房时）顺手按新地址重发邀请。页顶补“必须同一局域网/公网映射，手机 4G 与跨网请用服务器大厅”与防火墙说明，页底加“跨网连不上？改用服务器大厅”入口。
- 离房进不去：`leave_room` 原来直接 `room.seats[seat] = {}`，席位与凭证一并销毁，房主离开还会把房间置 CLOSED，于是只能靠房主踢人、房主误离就无解。现在保留席位、只置 `online=false` 并记 `leftAt`/`lastSeen`，等待室下清 swapProposal、rev+1、重置准备，返回 `kept=true`；新增 `rejoin_room(seat_token)` 凭原凭证回席（房间未关即可）。`lobby_net.gd` 的 `lobby_leave` 不再清连接上的 seatToken，新增 `lobby_rejoin`；`lobby_client.rejoin_room()`；`home.gd` 离房后保留 `lobby_token`/`lobby_room_data` 并提示“90 秒内可回到原席”，大厅页出现“回到房间”按钮（未连大厅时先自动连再补做 rejoin），失效则提示“原席位已失效（房间已关闭或被清席）”。等待室本来就只有一个“离开房间”。
- 空房不关：原 `expire_idle(600, 3600)` 用 `room.updatedAt` 判 idle，而每秒的 `lobby_room` 轮询会 `set_online` 刷 `updatedAt`，空房永远回收不掉。改为 `set_online` 只写 `seat.lastSeen`；`expire_idle(soft_idle=90, hard_idle=3600, playing_soft=600)` 三档：两席全空立即关；两席都离线按 `max(leftAt, updatedAt)` 计等待室 90 秒、对局 600 秒；仍在线但 `lastSeen` 超 1 小时按 stale 关。大厅扫描 30 秒→15 秒。
- 回归：`test_net_lobby_rejoin` 重写为 34 断言（留席、凭凭证回房、可重复回房、清席后凭证失效、89 秒不回收/91 秒回收、两席全空立即关）；`test_net_lobby_service` 130 断言（把“空房未开局即关房”改为“留席 + 超时回收”）；`test_net_home_direct` 加轮询断言；`test_net_direct_facade` 19/0、`test_net_home_direct_fj/ins` FAILS 0、`test_net_lobby` 45/0、`test_net_lobby_multi` 14/0、`test_net_lobby_plain` 8/0、`test_net_server_ui` 0 fails、`test_net_ui_clicks` 0 fails、`test_net_ui_updates` 51/0、`test_net_manifest` 9/0。
- 落地：提交 `cc8001d` 并推送；服务器升级到 `cc8001d`（`INSTALL_EXIT=0`，`scs-verify` 四项 OK，`LOBBY_RESTORE {"rooms":4}`，新进程日志无 `wsl_peer` 解析报错）。安装包：`SCS-PC.exe`（1.0.7.0，157,793,584 字节，SHA-256 `277E9259…`）、`SCS-Android.apk`（1.0.7 / code 8，87,045,789 字节，签名仍 `9fe38659…` 可覆盖安装，SHA-256 `9D030B5B…`）。作品摘要未变。


## 13. 12/17 直连：“加入方能进对局、房主不行”

- 复现方式：两个独立 Godot 进程各跑 `home.tscn`，一个建房写邀请、一个粘贴加入，双方都点“进入联机盘面”。结论：**房主其实能进**（`main_spawned=true`、`net_seat=a`、`board_ready=true`、状态栏“联机 · 席位 a / 苏军 · 序号 0 · 第 1 回合 …”），卡住的是房主**看不到可以点**。
- 根因：直连页“进入联机盘面”按钮的颜色与文案是 `_render_net_direct()` 那一刻按 `is_seat_online("b")` 定的。房主建房时对手还没来 → 画成灰色“等待对手连接”；对手握手完成后页面从不重建（只刷新底部状态文字），房主就一直对着一颗灰按钮。客机那边有 `page == "net_wait"` 的自动进入，房主没有任何自动路径，于是“加入方能进、房主不行”。
- 修复：新增 `_direct_gate_state()`（房主看 b 席是否在线、客机看自己 status），`_process` 里只在它变化时 `call_deferred("_render")` 重建一次；纯客机进程（`net_host == null`）ready 后直接进盘面，与大厅等待室一致；房主仍需自己点一次（他是裁判）。
- 顺带修的三个真问题：
  - 端口被占时建房直接失败，提示“端口 7777 无法监听”，玩家只会理解成“连不上”。现在遇到 `PORT_BUSY` 且填了固定端口时自动改用空闲端口重试一次，并把新端口写回输入框。
  - 邀请里的证书 PEM 尾巴带一个非 UTF-8 字节，JSON 序列化后成为 U+FFFD（邀请 base64 里能解出 `77+9`）。安卓端 `x509_cert_from_pem` 对脏尾巴更敏感，新增 `_clean_pem()` 只保留到 `-----END CERTIFICATE-----`。
  - 直连地址排除虚拟网卡、多网卡可换地址（见第 12 节）。
- 回归：`test_net_home_direct` 新增两条断言（房主页门槛状态变 `host:1`、页面出现“进入联机盘面”文案），并保持“只靠菜单 `_process` 驱动握手”的写法；`test_net_direct_facade` 19/0、`test_net_ui_sync`/`test_net_ui_clicks`/`test_net_ui_updates` 全绿。
- 跨进程实测记录：`user://probe/host_result.json` 与 `guest_result.json` 双方 `still_in_match=true`、`seq=0`，房主状态栏正确显示“等待对手”（客机探针后进入盘面，属正常语义）。



## 14. 12/17 大厅连不上：根因是链路，修复是换入口

- 现象：`216.144.231.134`（sslip.io）在大厅点连接一律超时，SSH 18820 也常常连不上，但云主机侧 `paramiko` 一切正常。
- 量化证据（上海移动出口 `117.185.182.174`）：ping 丢包 25%、1400 字节 DF 包丢 66%、TCP 443 三次握手 3 次只成功 1 次，18820/18080 端口探测 0/3。服务器侧 `tcpdump` 抓包显示：**上行（客户端→服务器）正常，下行（服务器→客户端）数据段几乎全丢**，TLS Certificate 永远收不全 —— SYN-ACK 60 字节能过，1024/512 字节的段反复重传却拿不到 ACK，`MTU 1400/1000/800/576/460`、关 GSO/TSO/GRO、`initcwnd 1` 全部无效。同时 `cloudflare.com`、`bing.com` 的 TLS 能完整走完，说明不是"出境全断"，而是这条到该 IP 的路径下行被丢包/限速。
- 结论：**不是服务器程序、不是证书、不是 Godot、不是本机防火墙**，是这条跨境链路的单向质量。改服务器 TCP 参数无解。
- 修复：给大厅加一条 Cloudflare 隧道入口（`cloudflared tunnel --url http://127.0.0.1:7788`），客户端改连隧道域名。实测：TLS 握手 0.4–3.6 秒成功，WebSocket `101 Switching Protocols` 3/3 成功，Godot 侧 `LobbyClient` 走完握手并拿到 `lobby_result` + `lobby_pong`，`opened in ~2.1s`。
- 客户端改动：
  - `scripts/net/wss_client.gd`：`cert_pem` 为空时改用 `TLSOptions.client()`（系统/内置根证书链），不再强制证书固定；只有自签直连才用 PEM。
  - `data/net/default_lobby.json`：主入口 = 隧道域名（`port 443`，`certPem` 内置 Google Trust Services 的 WE1 / R4 / R1 与 ISRG Root X1/X2 信任链）；新增 `fallbacks` = 原固定 IP 直连（自带原自签 PEM）。`TLSOptions.client()` 无参在这版 Godot 上会 `SSL module failed to initialize`，所以公有 CA 入口也必须显式给信任链。
  - `scripts/ui/home.gd`：`_lobby_parse_server_entry()` 支持空 PEM 入口；`_lobby_pick_entry()` 按每 3 次重试轮换入口（主入口 → 备用 → 回主入口）；`_lobby_is_builtin_entry()` 让"当前连的是内置入口"不再被当成自定义服务器；去掉"证书缺失无法连接"的硬拦。
- 服务器侧：`/etc/systemd/system/scs-tunnel.service`（`cloudflared`，`Restart=always`，二进制在 `/usr/local/bin/cloudflared`）；`scs-endpoint.timer` 每 2 分钟把当前隧道域名写 `/opt/scs/lobby_endpoint.txt`，域名变化追加到 `/opt/scs/lobby_endpoint_changes.log`。诊断期间改过的 MTU / offload / initcwnd 已全部还原（MTU 1500、GSO/TSO/GRO on、默认路由去掉 initcwnd）。
- **已知限制**：`trycloudflare.com` 的 quick tunnel 域名是每次重启随机生成的。当前域名 `web-mouse-defensive-refugees.trycloudflare.com`。只要 `scs-tunnel` 不重启，域名不变；重启后要查 `/opt/scs/lobby_endpoint.txt`，改 `data/net/default_lobby.json` 的 `host`/`commonName` 并重新出包。要长期固定域名，需要一个自有域名挂到 Cloudflare（换成命名隧道）。
- 回归：新增 `tests/test_net_lobby_entries.gd`（20 断言：主/备入口解析、轮换粒度、内置入口判定、空 PEM 入口）；`test_net_default_lobby` 同步更新为隧道主入口 + 真实时间退避等待，FAILS 0；`test_home_menu` / `test_net_server_ui` / `test_net_lobby`(45) / `test_net_home_direct` / `test_net_wss`(22) / `test_net_lobby_reconnect_retry`(17) 全绿。
- 落地：提交 `d694d5a`。安装包：`SCS-PC.exe`（1.0.9.0，157,810,272 字节，SHA-256 `46FF5825…FF05`）、`SCS-Android.apk`（1.0.9 / code 10，87,049,885 字节，签名 `9fe38659…8056` 可覆盖安装，SHA-256 `44DA602F…150B`）。作品摘要未变（服务端无需升级）。

## 15. 12/17 掉线：客户端断了不重连，隧道改由入口轮换兜住

- 现象：大厅连上之后过一阵“掉线”，界面停在“已断开大厅”，必须手动点连接才能回来。
- 取证（服务器，12/17 全天）：`scs-lobby` 进程从 11:54 起一直活着（`LOBBY_READY` 后无重启、无 OOM，内存 596/1967 MB）；`caddy` 只有扫描器打进来的 502，无异常。`scs-tunnel` 13:45:25–13:46:07 连续 12 次 `status=203/EXEC`——那是当时替换 `/usr/local/bin/cloudflared` 二进制留下的空窗，systemd 找不到可执行文件，不是运行期崩；13:46:10 起恢复正常。也就是说**服务端没掉线**，掉的是客户端那条 WS。
- 根因（代码）：`home.gd` 的断线重试守卫是 `if not lobby_connect_auto_retry or lobby_server_welcomed: return false`——**一旦连上过大厅（拿到 `hello`），再断就永不重试**，只把状态写成“已断开大厅”。叠加上第 14 节量化的下行丢包，任何一次断流都会变成“只能手点重连”。
- 修复（`scripts/ui/home.gd`）：
  - 新增 `lobby_reconnect_wanted` / `lobby_reconnect_attempt` 与常量 `LOBBY_RECONNECT_MAX_ATTEMPTS := 200`。掉线走**独立配额**（约 10 分钟、退避封顶 3 秒），不占首连的 30 次。
  - `_lobby_poll()` 检测到 `last_error` 且已 `welcomed`：置重连标志、保住 `lobby_token`/房号、置 `lobby_rejoin_pending`，交给退避重连；连上后 `hello` 回包沿用既有逻辑自动 `rejoin_room` 回原席。
  - `_lobby_open_connection()` 在重连时同样走 `_lobby_pick_entry()` 轮换入口（隧道 ↔ sslip 直连），不再钉死断掉的那条路。
  - 连上即复位重连计数；手动“连接”也复位。
- 回归：新增 `tests/test_home_lobby_watchdog.gd`（14 断言：掉线进重连、保席位、挂回房、退避排期、计数递增、配额用尽停手并提示、首连不吃重连配额、主备入口不同），ALL PASS；`test_net_lobby`(45) / `test_net_lobby_rejoin`(34) / `test_net_lobby_reconnect_retry`(17) / `test_net_default_lobby` / `test_net_lobby_entries` / `test_net_server_ui` / `test_home_menu` 全绿。
- 另一处同批修复：等待室与建房页的作品/剧本/阵营三个 `OptionButton` 关掉 `fit_to_longest_item`、固定宽度并裁字，选完不再整页重建（改由服务器 `room_info` 回包重建一次）——原先换作品时宽度随最长条目伸缩、选完立刻销毁重建，观感就是“选项卡在跳”。
- 落地：提交 `643b67f`（下拉）、`47c7cfc`（掉线重连）。服务端未改，摘要不变。
