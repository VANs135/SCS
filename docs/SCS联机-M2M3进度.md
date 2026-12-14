# SCS 联机进度 · M2 直连收尾与 M3 大厅底座

- 日期：2026-12-14
- 口径：`docs/SCS联机方案-P2P直连与服务器大厅.md`
- 结论：M1 裁判层保持通过；M2 直连补上心跳、掉线暂停、内容清单与房主重启续开，玩家可见的好友直连准备室和盘面命令入口已接通；M3 大厅账本、WSS 入口、裁判启动器、跨进程全链路、服务器大厅页面及“创建→双方准备→房主开局→双方进盘面”已跑通，裁判自动重启后客户端可自动取新邀请并恢复原席。

## M2 好友直连

| 能力 | 落点 | 验证 |
|---|---|---|
| 自签证书 + TLS 固定信任 + WSS | `scripts/net/direct_host.gd`、`wss_client.gd` | `test_net_wss.gd` 22 PASS |
| 邀请一次凭证 / 原席续局凭证 | `direct_host.gd` 的 `tokens_<matchId>.json` | 凭证错误、重连、房主重启 |
| 房主本机席位也经裁判 | `direct_match.gd` 的 `HostSeat/HostLocalLink` | 门面 19 PASS |
| 阻断本机抢远端席 | `direct_host.local_attach()` 只允许一个本机席 | 心跳测试 |
| 心跳探活 10s / 30s 掉线 | `direct_host._heartbeat()` | `test_net_heartbeat.gd` 11 PASS |
| 掉线暂停 | 任一席位不在线时，命令/答复返回 `PAUSED` | 同上 |
| 作品内容清单 | `scripts/net/content_manifest.gd`，开局写入存档，邀请带摘要 | `test_net_manifest.gd` 9 PASS |
| 续局校验同版 | `match_session.resume()` 比对清单，差异报 `PACK_MISMATCH` | 清单测试 + 重启续开 |
| 房主重启后原席回来 | `direct_match.resume_host()` 从检查点恢复并重发邀请 | `test_net_direct_facade.gd` 19 PASS |
| 本席盘面视图镜像 | `scripts/net/view_mirror.gd`，同步回合/阶段/天气/控制区/单位/初设/公开战斗 | `test_net_board.gd` 19 PASS |
| 盘面命令入口 | `app.gd` 把初设、移动、战斗、炮击、结束阶段与待选答复改为 `Command/Answer` | 同上 + `test_net_board_move.gd` 9 PASS |
| 空袭命令入口 | `protocol.gd` 的 `air_strike`/`air_split`；`MatchSession._do_air_strike()` 点名后逐枚结算，`_do_air_split()` 落 1.9b 拆分；`barrage` 批次识别 `air_strike` 标；盘面空袭点名/续算/拆分改走 `_net_submit` | `test_net_air_strike.gd` 34 PASS |
| 通用待选窗 | 盘面覆盖损失、撤退逐格、撤退折损、推进、超堆叠、爆桥、增援、炮击减损 | `test_net_board.gd` 覆盖战损窗与答复 |

### 关键修正

- `MatchSession.setup_new()` 过去不写 `match_id`，房主重启后 `DirectHost` 从 `tokens_.json` 换到 `tokens_<matchId>.json`，续局凭证对不上。现在新局从 store 继承对局编号，必要时生成。
- TCP/TLS/WS 握手后连接留在 `pending` 并继续轮询，避免只收第一条 hello、后续命令不再被读；发送后立即泵一次，保证 7 KB 级 welcome 大帧出站。
- 内容清单只纳入作品 JSON、作品脚本和核心规则脚本，贴图/字体/音频不参与严格校验；`rostov-41` 的目录名是 `rostov`，以 `work.json` 的 `workId` 反查。
- 盘面待选回答被裁判接受但同一项仍需继续作答时（例如增援批次只进了一部分），客户端会清掉 `_net_last_decision_id` 并把同一窗口重新打开，不再出现“窗口关了、按钮没了、只能干等”。
- 大厅房主开局时若启动回包尚未带本席邀请，会把 `lobby_match_requested` 标为已请求，避免下一秒又发一次 `lobby_match` 导致重复入席；本机对局记录的 `workId/scenarioId` 也从房间信息补齐。

## M3 服务器大厅

| 能力 | 落点 | 验证 |
|---|---|---|
| 六位房号、公开/私房、两席占座、rev、准备、开局编号 | `scripts/net/lobby_service.gd` | `test_net_lobby_service.gd` 99 PASS |
| 等待室房主换边 | `update_room()` 校验房主与 rev；交换 `hostSide/guestSide` 和两席阵营，推进 rev、清空双方准备；`home.gd` 等待室提供“交换阵营” | `test_net_lobby_service.gd` 99 PASS、`test_net_server_ui.gd` 28 PASS |
| 等待室房主改剧本 | `update_room()` 接收 `scenarioId` + 对应 `contentDigest`；服务端先整组校验再写入，两席改挂新摘要，推进 rev、清空准备；`home.gd` 等待室提供剧本下拉，客机刷新可见 | `test_net_lobby_service.gd` 99 PASS、`test_net_server_ui.gd` 28 PASS |
| 房主离开关闭空房；开局后保留席位 | 同上 | 同上 |
| 私房整条不进公开列表 | 同上 | 同上 |
| 大厅账本导出/导入 | `lobby_service.export_state/import_state/save_to` | 重启后房号可查 |
| 大厅开局失败回滚 | 启动器失败/空邀请/邀请挂载失败时 `abort_start()` 立即回等待室，房主可直接重试；`enginePath` 为空不再伪造空邀请 | `test_net_lobby.gd` 45 PASS |
| TLS/WSS 大厅入口 | `scripts/net/lobby_net.gd` | `test_net_lobby.gd` 45 PASS |
| 大厅客户端请求/响应配对 | `scripts/net/lobby_client.gd` | 同上 |
| 大厅往返时间显示 | `lobby_client.last_rtt_ms` 记录带 reqId 请求的往返；已连接后每 3 秒发一次 `lobby_ping`，服务器大厅顶部与等待室状态显示“往返 N ms · 良好/一般/较差” | `test_net_lobby.gd` 45 PASS |
| 裁判配置、端口、进程启动 | `scripts/net/match_launcher.gd`；`pick_port` 以 `0.0.0.0` 探针避开裁判已占端口 | `test_net_launcher.gd` 13 PASS |
| 无界面大厅 | `server/lobby_main.gd`，支持 `--config=`、2s 账本落盘、恢复 | 跨进程探针 8 PASS |
| 大厅索引租约 | `LobbyService.acquire_index_lease()` 在索引路径旁写 pid + 随机 token + 2s 心跳；活着的旧大厅拒绝新实例，心跳过期后新实例接管；`lobby_main` 启动失败会释放、心跳失败即退出 | `test_net_lobby_lock.gd` 10 PASS |
| 裁判进程租约 | `match_lease.gd` 以 matchId + 随机 token 写裁判心跳；`attach_match` 保存租约路径/token，`refresh_leases` 与重启导入优先看租约而不是 pid；`match_main` 每 5s 续租，失败即退出 | `test_net_match_lease.gd` 12 PASS、`test_net_lobby_match_lease.gd` 10 PASS、真实 `match_main` 探针心跳变化 |
| 裁判存档独占锁 | `match_store.gd` 在 `<saveDir>/<matchId>/store.lock` 写 pid + token + 5s 心跳，TTL 12s（短于裁判租约 20s，避免自动重启被旧锁挡住）；第二裁判同局启动得到 `STORE_LOCKED`；`match_main` 取得锁后才读/写存档，正常退出释放 | `test_net_match_store_lock.gd` 10 PASS；真实双 `match_main` 探针：第一个 ready，第二个 `STORE_LOCKED` |
| 裁判自动重启 | 租约过期或 pid 退出时，`LobbyService` 先调用 `restart_fn`；`lobby_main._restart_match()` 用原 `match_config.json` 重新挑端口/写新租约重启裁判，删旧邀请后再等新邀请，成功后 `attach_restarted()` 保留房间 `playing` | `test_net_lobby_restart.gd` 8 PASS；真实大厅进程杀裁判后自动重启 15 PASS（房间仍 playing、换发新邀请） |
| 自动重启后客户端热重连 | `GuestSeat` 保存大厅地址/证书/本席 token；链路断开后自己开一条大厅 WSS，发 `lobby_match` 取新邀请，校验 `matchId` 与内容摘要后用原 `resumeToken` 连新端口；原续局凭证失效时允许退回新邀请的一次性 token 再试一次；`ClientSession.rebind()` 保留席位/凭证、清旧 seq/局面；`home.gd` 从实时大厅或最近对局记录传入重连材料；`app.gd` 在重连时清空 `_net_last_seq` 并在新 welcome 后强制重放视图/待选；`WssClient.latency_ms` 仅作为测试注入点，生产默认 0 | `test_net_lobby_reconnect.gd` 23 PASS（真实本地 WSS、75ms 单程/约 150ms 往返、裁判同存档恢复、新端口邀请、5 秒内恢复、app 序号重放、重连新链路仍带延迟）；真实大厅进程 + 真实 `match_main` 联合探针 20 PASS（裁判被杀后 22.19 秒恢复原席/原序号） |
| 大厅建房→开局→拉起裁判→双端入席 | `lobby_main._launch_match()` 等邀请文件回包 | 跨进程全链路 16 PASS |
| 开局后邀请按席下发 | `lobby_service.attach_match()`、`match_for_seat()`；只返回本席邀请 | `test_net_lobby_service.gd` 99 PASS |
| 服务器大厅 UI | `home.gd` 连接、公开房、房号/私房加入、创建、等待室、双方准备、房主换边/改剧本、房主开局、最近对局、已存服务器档案 | `test_net_server_ui.gd` 28 PASS |
| 大厅真实裁判进盘面 | `lobby_net.lobby_start` 拉起 `DirectHost`，两席各取 `SCS1:` 邀请进盘面 | `test_net_lobby_match.gd` 14 PASS |
| 裁判租约巡检 | `LobbyService.refresh_leases()` 优先核对租约；租约过期/pid 退出时先自动重启，失败才回等待室并保留席位、准备状态，两席先置离线；`LobbyNet` 每 2 秒巡检 | `test_net_lobby_service.gd` 99 PASS、`test_net_lobby_restart.gd` 8 PASS |
| 大厅重启旧局兜底 | `import_state()` 不再只看 `matchPid` 是否非零：核对裁判租约与进程存活；租约/进程失效时先尝试自动重启，仍失败才回等待室并清在线标记，存活旧局保持 `playing` | `test_net_lobby_service.gd` 99 PASS、`test_net_lobby_restart.gd` 8 PASS |
| 大厅重启旧局邀请恢复 | 裁判每 5 分钟原子刷新 `invite.json`；大厅账本只保留邀请文件路径、不写明文邀请；`match_for_seat()` 在内存邀请为空时从该路径重挂两席邀请并恢复端口 | `test_net_lobby_service.gd` 99 PASS；裁判刷新探针文件内容更新 |
| 罗斯托夫 2.2 全四回合 | 逐半回合结束、自动完成增援窗，推进到 `lastTurn` 终局并恢复终局存档 | `test_net_full_scenario.gd` 113 PASS |
| 阶段边界检查点 | `end_phase` / `setup_confirm` 提交成功后原子写 `checkpoint.json`；崩溃恢复按最近检查点 + 后续日志，不再从开局重放整局 | `test_net_full_scenario.gd` 113 PASS |
| 罗斯托夫 2.2 带实战全剧本 | 第 1 回合苏军真实移动、`28.11` 战斗掷骰、守方战损/逐格撤退、攻方推进、一次轴心炮击，再走完全四回合并恢复终局存档 | `test_net_full_ops.gd` 120 PASS |
| 联机初设落位与确认 | AFB 5.0 真实 `pendingSetup`：轴心席位把 `C042` 放到相邻候选格、确认初设，验证越席拒绝、确认后不能落位和存档恢复 | `test_net_setup.gd` 18 PASS |
| 联机初设盘面入口 | 房主 app 选好 `C042` 后调用 `_on_setup_hex` 走裁判落位，客机镜像看到新格；`_confirm_setup_side` 让双方退出初设 | `test_net_board_setup.gd` 11 PASS |
| 多房隔离 | 同一大厅进程两间房同时准备/开局，房号、端口、matchId、席位邀请逐房隔离 | `test_net_lobby_multi.gd` 14 PASS |
| M4 并发压力 | 同一大厅 6 房、12 条真实 WSS 客户端；6 个房主在同一帧提交开局并同时提交重复开局；重复请求只复用同一 `matchId`，starter 每房只调用一次 | `test_net_lobby_stress.gd` 72 PASS（6 房 278ms 完成，matchId/端口/两席邀请互不串） |
| M4 长多轮弱网 | 75ms 单程下连续 13 次阶段提交推进到第二回合，中途断线换新客机会话；每步确认最大 228ms | `test_net_long_weak.gd` 50 PASS |
| M4 真实双裁判进程容量 | 真实大厅进程同时拉起两个 `match_main`，两间房各取本席邀请并连到真实裁判；两裁判 pid/端口/对局编号/邀请互异 | 临时探针 35 PASS；冷启动到两客机 ready 2925ms（pid 26448/28028，端口 7960/7961） |
| M4 四真实裁判进程容量与短稳 | 真实大厅同时拉起四个 `match_main`，四房各自取本席邀请、连真实裁判进入 ready；之后 10 秒内持续 poll，检查裁判租约仍新鲜、四客机仍 ready | 临时探针 71 PASS；冷启动到四客机 ready 4669ms（pid 16768/18324/34508/14876，端口 7928–7931）；10 秒短稳全绿 |
| M4 四真实裁判 + TLS 往返延迟 | 同一四房探针把大厅与客机 WSS 都注入 75ms 单程（约 150ms 往返），模拟跨公网 TLS 往返；仍同帧四房开局并短稳 10 秒 | 71 PASS；四客机 ready 9062ms；四裁判租约与四客机 10 秒短稳全绿（pid 4884/34032/31152/34564，端口 7936–7939） |
| M4 四真实裁判 60 秒长稳 | 四真实裁判 + 四客机在 75ms 单程下持续 60 秒；每 250ms 检查裁判租约新鲜度与客席 `ready`，期间修复原子租约读取空档 | 71 PASS；四客机 ready 7840ms；60 秒内 0 次掉线（pid 12472/4612/10972/4188，端口 7960–7963） |
| M4 六真实裁判进程容量与长稳 | 真实大厅同帧拉起六个 `match_main`，六房各自取本席邀请、连真实裁判进入 ready；75ms 单程下先跑 10 秒，再跑 60 秒，每 250ms 检查六裁判租约与六客席 `ready` | 10 秒 103 PASS、六客机 ready 9301ms；60 秒 103 PASS、ready 9305ms、0 次掉线（pid 31536/26984/23280/34644/27096/23488，端口 7970–7975） |
| M4 八真实裁判进程容量 | 同一探针扩到八房，真实大厅同帧拉起八个 `match_main`，75ms 单程下短稳 10 秒 | 135 PASS、八客机 ready 13484ms、10 秒 0 次掉线（pid 25312/21232/20728/24368/30940/6652/15148/3040，端口 7980–7987）；距 `MATCH_INVITE_WAIT_MS=15000` 仅约 1.5 秒余量 |
| M4 反向代理明文入口 | `LobbyNet.start()` 增加 `plainWs`：默认仍为 WSS 直连；代理模式只绑定 `127.0.0.1`，免 TLS 接受 WebSocket；`lobby_main` 从 `publicCertPath` 读取 fullchain、按 `publicPort`/`publicCommonName` 写服务器信息 | `test_net_lobby_plain.gd` 8 PASS；`test_net_lobby.gd` 45 PASS；无真实 Caddy/公网证书实测 |

### 大厅启动

```text
godot --headless --path E:\Project_SCS\SCS --script res://server/lobby_main.gd -- --config=<json>
```

配置字段：`port`、`infoPath`、`saveDir`、`indexPath`、`inviteHost`、`enginePath`、`projectPath`、`matchPortBase`。反向代理部署另加 `plainWs`、`bindHost`、`publicPort`、`publicCertPath`、`publicCommonName`；`plainWs=true` 时大厅只接受回环上的明文 WebSocket，客户端仍走代理的 WSS，证书固定用 `publicCertPath` 的 fullchain。完整部署、兼容与回滚见 [M4 上线手册](SCS联机-M4上线手册.md)。
`enginePath` 为空时没有可启动的裁判，`lobby_start` 会明确返回失败并回滚房间；不再伪造空邀请。填 Godot 可执行文件后，开局会拉起 `server/match_main.gd`，并把邀请文件回给两席。

## M4 异常停机

| 能力 | 落点 | 验证 |
|---|---|---|
| 保存后、回执发送前崩溃恢复 | `MatchSession._persist()` 先把新状态、待选和回执追加到 `log.jsonl`，成功后才返回 `committed`；恢复走旧 `checkpoint.json` + 日志，`_restore` 连同 `receipts` 一起恢复；同一 `commandId` 重发命中回执返回 `duplicate`，不重复结算；恢复后还能继续追加 | `test_net_crash_before_reply.gd` 18 PASS |
| 写盘失败不确认未保存操作 | `_persist()` 失败时 `_restore(before)` 回滚状态/序号/回执并返回 `STORE_FAILED`；存储恢复后同一命令可重提；阶段检查点写失败不回滚已提交日志，命令仍可恢复 | `test_net_store_failure.gd` 17 PASS |
| 旧局包版本不符拒绝恢复 | `MatchSession.resume()` 用存档里的 `content` 与当前 `Manifest.build()` 比较，差异返回 `PACK_MISMATCH`；不静默换新包，也不改写原档 | `test_net_pack_mismatch.gd` 9 PASS |
| 裁判与大厅同时中断后重试 | `GuestSeat` 的 `_begin_reconnect` 不把大厅不可达判死；`_poll_reconnect` 每 2.5 秒重开大厅 WSS、重新请求本席邀请；大厅同端口同证书恢复并挂载重启裁判后自动恢复 | `test_net_lobby_reconnect_retry.gd` 17 PASS |
| 大厅进程重启后活动局恢复 | 大厅索引每 2 秒落盘；`acquire_index_lease` 在旧心跳仍新鲜但持有 pid 已死时允许立即接管；`import_state` 保留 `playing`，`match_for_seat` 从裁判邀请文件重新挂回本席邀请 | `test_net_lobby_restart_active.gd` 22 PASS；真实进程探针 32 PASS，重启裁判后 20.77 秒恢复 |
| 存档备份恢复 | 整局目录复制到独立备份；删除原档后从备份回滚；旧检查点 + 后续日志重建同一 seq/阶段/行动方；旧 commandId 仍走回执；恢复后继续提交并再次重启 | `test_net_backup_restore.gd` 21 PASS |

## 审查修正（本轮已落地）

| 问题 | 修正 | 验证 |
|---|---|---|
| 重复 `lobby_start` 拉起第二个裁判 | `lobby_net.gd` 只在 `duplicate=false` 时调用 `starter`；重复请求仍返回同一 `matchId` | `test_net_lobby.gd` 45 PASS，重复请求 `starter_calls=1`；`dup_dispatch_probe.gd` 复验 |
| 日志截尾后新记录不可见 | `match_store.append_commit()` 追加前先 `load_latest()`；尾部损坏先 `repair_log(validLines)`，再校验目标序号；`match_session.resume()` 同样修复尾记录 | `trunc_probe.gd`：修复后 `seq=2,truncated=0,records=2`；M1 新增半行恢复用例 |
| 裁判进程重启覆盖存档 | `server/match_main.gd` 先 `load_latest()`/`MatchSession.resume()`；没有检查点但日志非空时报“存档不完整”，不再从 seq 0 盖写 | 同一局启动两次均输出 `seq=1`，存档仍从原检查点续上 |
| WS 半开连接永久占用 | `direct_host._poll_conn()` 以 WS 真正 OPEN 为界计时；12 秒未完成升级即回收，并限制 pending 上限 | `test_net_wss.gd` 22 PASS；心跳回归通过 |
| 多门炮击待选互相覆盖 | `match_session` 增加 `step_queue`，当前 `stepPending` 答完再取下一项；快照一并保存 | 代码路径修正；M1 回归通过 |
| 客机收不到入席拒绝 | `GuestSeat.poll()` 读取 `ClientSession.last_error`，界面进入 `error` | `test_net_direct_facade.gd` 19 PASS，新增过期邀请用例 |
| 大厅账本明文席位凭证 | `export_state()` 只导出 `token/resumeToken/inviteToken` 的 sha256 摘要；导入后原凭证仍可验 | `test_net_lobby_service.gd` 99 PASS；索引文件不再含原凭证 |
| 私房邀请入席后仍可复用 | 私房成功入席即清空 `inviteToken`，房主可重新签发 | 服务测试覆盖“重启后房主可重发私房邀请” |
| 增援待选答复后仍列旧组 | `DecisionFlow._apply_reinforcement()` 在 `resolve_reinforcement()` 后重算 `reinforcement_choices`，已入场/移区/放弃的组不再重复出现，全部答完才收尾 | `test_net_full_scenario.gd` 113 PASS |
| 裁判冷启动超过 3 秒被误判失败 | `lobby_main._launch_match()`/`_restart_match()` 等邀请文件从 3 秒延长到 15 秒；只在超时后才判失败并杀进程 | 真实大厅进程探针首次开局成功；长等待不影响正常开局 |
| 同一轮拒绝被后续 committed 清空 | `ClientSession._apply_committed()` 不再清 `last_error`；只有 `T_WELCOME` 清旧错误，异步拒绝保留到 UI 提示 | `test_net_error_feedback.gd` 4 PASS |
| 空袭绕开裁判 | 新增 `air_strike`/`air_split` 命令；`_do_air_strike()` 点名+结算，`_do_air_split()` 落 1.9b 拆分；`_do_barrage()` 识别 `air_strike` 标并把空袭并入同格炮击；盘面空袭点名/续算/拆分改走 `_net_submit`，不再本机直接掷骰 | `test_net_air_strike.gd` 34 PASS |
| 租约/大厅重启回退后仍显示客席在线 | `_reset_to_waiting(..., clear_online=true)` 把两席置离线；`LobbyNet` 按连接绑定席位并在断线时置离线；等待室收到离线状态后自动 `lobby_online(true)` | `test_net_lobby_service.gd` 99 PASS、`test_net_lobby.gd` 45 PASS、`test_net_server_ui.gd` 28 PASS |
| 裁判自动重启后客户端仍需手动重进 | `GuestSeat` 断线后向大厅取本席新邀请并自动换端口/换邀请；`ClientSession.rebind()` 清旧序号，`app.gd` 重连期间清视图缓存、welcome 后强制重放，避免序号相同导致盘面/待选不刷新 | `test_net_lobby_reconnect.gd` 23 PASS |
| 第二裁判选到已被占用的端口 | `Launcher.pick_port()` 只探 `127.0.0.1`，在 Windows 上会选中已被 `0.0.0.0` 裁判占用的端口，第二个 `match_main` 随后 bind 失败；改为探 `0.0.0.0`，与 `DirectHost` 一致 | `test_net_launcher.gd` 13 PASS（新增占用端口跳过用例）；真实双裁判探针 35 PASS |
| 原子租约/存档锁的读取空档 | 租约和 `store.lock` 都用“临时文件 + rename”替换；Windows 上外部读者可能刚好读到目标文件缺失或半份 JSON，从而把正常续租误判成裁判死亡/无锁。`MatchLease.read()` 与 `MatchStore.read_lock()` 改为 5 次、每次 10ms 的短重试 | `test_net_match_lease.gd` 12 PASS、`test_net_match_store_lock.gd` 10 PASS、`test_net_lobby_match_lease.gd` 10 PASS；四真实裁判 60 秒长稳 71 PASS，0 次误掉线 |

## 回归汇总

```text
test_net_match_flow      65 PASS（含截尾恢复与视图字段）
test_net_clients         35 PASS
test_net_wss             22 PASS
test_net_direct_facade   19 PASS（含过期邀请、续局凭证）
test_net_heartbeat       11 PASS
test_net_manifest         9 PASS
test_net_lobby_service   99 PASS（含开局邀请按席下发、租约巡检、回退离线/重启兜底、等待室换边与改剧本、旧局邀请文件恢复）
test_net_lobby           45 PASS（含重复开局门禁、失败/空邀请回滚、大厅断线置离线、往返时间）
test_net_lobby_plain      8 PASS（反向代理明文入口：回环绑定、无证书、hello 往返）
test_net_error_feedback    4 PASS（拒绝后紧接 committed 仍保留可提示错误）
test_net_launcher        13 PASS（含 0.0.0.0 占用端口跳过）
test_net_lobby_lock      13 PASS（索引租约、2s 续租、活实例拒绝、心跳过期接管、持有 pid 已死时立即接管、接管者写回 pid）
test_net_match_lease     12 PASS（裁判租约写读、token/对局绑定、过期与续租）
test_net_lobby_match_lease 10 PASS（pid 失效但裁判心跳新鲜仍 playing、重启接管、心跳过期回等待）
test_net_match_store_lock 10 PASS（存档独占锁、第二裁判拒绝、心跳过期接管、释放清理）
test_net_lobby_restart   8 PASS（租约过期先尝试自动重启，成功后保持 playing，失败才回等待室）
test_net_lobby_reconnect 23 PASS（大厅局断线后自动取新邀请、换新端口、原 resumeToken 认领原席、5 秒内恢复、app 序号/待选重放；75ms 单程真实 WSS 延迟）
test_net_home_direct     13 PASS（好友直连准备室→盘面）
test_net_server_ui       28 PASS（两套菜单连大厅、建房入席准备、房主换边与改剧本、租约回退后自动恢复在线）
test_net_lobby_match     14 PASS（大厅回调真实裁判、双端进盘面、邀请路径登记）
test_net_board           19 PASS（盘面命令、战斗待选与答复）
test_net_board_move       9 PASS（盘面移动与客机镜像）
test_net_air_strike      34 PASS（空袭命令、点名/续算、回执去重与越席拒绝）
test_net_full_scenario  113 PASS（罗斯托夫 2.2 全四回合、增援窗、阶段检查点、终局存档）
test_net_full_ops       120 PASS（罗斯托夫 2.2 真实移动、战斗、炮击、撤退、推进与终局存档）
test_net_setup           18 PASS（AFB 5.0 初设落位/确认、越席拒绝、确认后封口与存档恢复）
test_net_board_setup     11 PASS（AFB 5.0 app 盘面初设落位入口、客机镜像与确认退出）
test_net_lobby_multi     14 PASS（同厅两房开局与邀请隔离）
test_net_lobby_stress    72 PASS（6 房/12 条真实 WSS，同帧并发开局与重复开局，278ms）
test_net_backup_restore  21 PASS（整局备份→删原档→备份恢复→旧命令回执→继续提交）
test_net_weak_network    21 PASS（75ms 单程/约 150ms 往返、重复提交、战斗待选、短断线重连与答复）
test_net_long_weak       50 PASS（两回合 13 次阶段提交，中途换客机，最大确认 228ms）
test_net_crash_before_reply 18 PASS（旧检查点+日志恢复已提交状态，重发原命令命中回执不重复结算）
test_net_store_failure  17 PASS（写盘失败回滚状态/序号/回执，存储恢复后可重提；检查点失败不丢已提交日志）
test_net_pack_mismatch    9 PASS（旧局清单与当前包不符时 PACK_MISMATCH，保留原档）
test_net_lobby_reconnect_retry 17 PASS（裁判与大厅同时中断后保持重试，恢复后原席/原序号）
test_net_lobby_restart_active 22 PASS（大厅进程重启后活动局仍 playing，旧席位凭证可取回本席邀请；有效租约不回退）
test_home_menu           88 PASS（本地大厅与单人流程未回归）
```

跨进程：大厅探针 8 PASS；索引租约双进程探针 8 PASS（心跳续租、第二实例被拒、心跳过期接管）；真实 `match_main` 探针租约心跳两秒内变化；真实双 `match_main` 同局存档锁探针：第一个 ready、第二个 `STORE_LOCKED`；大厅拉起裁判全链路 16 PASS；裁判进程同局重启两次均 `seq=1`。裁判自动重启：服务层钩子测试 8 PASS，真实 `_restart_match` 拉起 `match_main` 并换发新邀请 5 PASS；真实大厅进程杀掉裁判后自动重启 15 PASS（房间仍 `playing`，新邀请可用）。客户端热重连以真实本地 WSS + 同进程裁判重启验证 23 PASS；真实大厅进程 + 真实 `match_main` 联合探针 20 PASS：大厅租约过期自动重启后，客机在 22.19 秒内自动取新邀请恢复原席，`seq` 不变。大厅进程重启：真实大厅被 kill 后立即重启，活动局仍留 `playing`，旧房主凭证可查询；再杀裁判后 20.77 秒恢复原席、原序号，32 PASS。联合探针必须用 GUI 引擎可执行文件（`Godot_v4.7.2-stable_win64.exe`）作为 `enginePath`；console 包装器返回父进程 pid，`OS.kill` 只能杀包装器，不能作为裁判崩溃的等效测试。

## 玩家界面进度

`home.gd` 的“多人游戏”页已增加“好友直连”准备室：房主可编辑朋友访问地址（默认取本机非回环 IPv4）、创建裁判、生成 `SCS1:` 邀请、复制/按新地址换发邀请、显示对手是否在线；客机粘贴邀请、看到 `connecting/joining/ready/error` 与固定席位。连接对象仍是 `direct_match.gd` 的 `HostSeat/GuestSeat`，不绕过 WSS/TLS。客机就绪后可直接进入 `main.tscn`，盘面固定本席视角。

盘面已接这层门面：`app.gd` 把“初设落位/确认、移动、战斗指派、炮击、结束阶段、战损/撤退/推进/超堆叠/爆桥/增援/炮击减损待选”改为对裁判提交 `Command/Answer`；`view_mirror.gd` 把本席 `view` 投影回 `GameState`，不复制对手私有选择与随机数。房主本机席与客机都从裁判状态刷新盘面，测试已覆盖移动、推进到战斗、战斗指派、客机战损窗和答复。

“服务器大厅”页已接入：连接大厅、公开房列表、六位房号/私房邀请加入、创建房间（作品/剧本/阵营/房名/公开房）、等待室双方在线与准备、房主开局、离开房间、复制房号/邀请、最近对局记录与重连。大厅开局后由 `lobby_net` 拉起真实 `DirectHost` 裁判，各席拿自己的 `SCS1:` 邀请进入盘面；房主在本大厅模式下也作为 `GuestSeat` 入席，避免两套裁判。

## 尚未完成

1. **盘面所有待选窗的真实点击回归**：移动、战斗指派、战损待选已由 `test_net_board*` 覆盖；初设落位/确认由 `test_net_setup.gd` 覆盖裁判命令层、`test_net_board_setup.gd` 覆盖 app 落位/确认入口；炮击命令由 `test_net_full_ops.gd` 覆盖；盘面待选窗的真实鼠标点击（初设、炮击、空袭、撤退逐格、撤退折损、推进、超堆叠、爆桥、增援、炮击减损）仍待补。
2. **罗斯托夫 2.2 带实战的全剧本**：`test_net_full_ops.gd` 已把第 1 回合真实移动、`28.11` 战斗、战损/逐格撤退/推进、一次轴心炮击串进四回合并恢复终局；初设落位由 `test_net_setup.gd` 单独覆盖（AFB 5.0），长局仍需最终 VP 阈值的手工核对。
3. **M3 等待室配置与延迟显示**：请求往返时间（`lobby_client.last_rtt_ms`，连接后每 3 秒 `lobby_ping`，状态栏显示良好/一般/较差）、最多 8 组服务器档案、房主换边和房主改剧本均已做；改剧本会同步两席内容摘要并清空准备，避免用旧剧本摘要开局。
4. **裁判进程租约/崩溃恢复**：大厅索引租约、裁判 token 心跳、裁判存档独占锁 `store.lock` 与自动重启均已做；租约/pid 失效时 `lobby_main._restart_match()` 重新挑端口/写新租约拉起同一 `matchId` 的裁判，成功才保留 `playing`。真实大厅进程杀掉裁判后的端到端自动重启已跑通 15 PASS；客户端热重连已补：断线后向大厅取本席新邀请、换新端口、用原 `resumeToken` 恢复原席，`test_net_lobby_reconnect.gd` 23 PASS（含 75ms 单程真实 WSS 延迟）；真实大厅进程 + 真实 `match_main` 联合 20 PASS，裁判被杀后 22.19 秒恢复。大厅进程自身被 kill 后立即重启也已验证：活动局仍在索引里，旧房主凭证可查，真实联合 32 PASS；再杀裁判后 20.77 秒恢复。公网 TLS 抖动尚未在真实公网压测；本地 WSS 75ms 单程已在四/六真实裁判探针中模拟通过。
5. **弱网与并发**：75ms 单程/约 150ms 往返、短断线与同一 commandId 重复提交已由 `test_net_weak_network.gd` 21 PASS 覆盖到战斗待选、重连与答复；真实 WSS 热重连也已在该延迟下由 `test_net_lobby_reconnect.gd` 23 PASS 覆盖。两回合 13 次阶段提交、中途换客机由 `test_net_long_weak.gd` 50 PASS 覆盖（最大确认 228ms）。同厅两房隔离由 `test_net_lobby_multi.gd` 14 PASS 覆盖；大厅层 6 房/12 条 WSS、同帧并发开局与重复开局由 `test_net_lobby_stress.gd` 72 PASS 覆盖（starter 为测试替身）；随后真实大厅同帧拉起六个 `match_main` 的容量与长稳也已验证：10 秒 103 PASS、六客机 ready 9301ms，60 秒 103 PASS、ready 9305ms、0 次掉线（六裁判 pid 31536/26984/23280/34644/27096/23488，端口 7970–7975）；再扩到八房时 135 PASS、八客机 ready 13484ms、10 秒 0 次掉线（八裁判 pid 25312/21232/20728/24368/30940/6652/15148/3040，端口 7980–7987），但距 `MATCH_INVITE_WAIT_MS=15000` 只剩约 1.5 秒余量。真实双裁判进程容量已由临时探针验证：35 PASS，两客机 ready 2925ms；四真实裁判进程容量与 10 秒短稳也已验证：71 PASS，四客机 ready 4669ms，四裁判租约持续新鲜；同一四房探针加 75ms 单程 TLS 延迟后仍 71 PASS、四客机 ready 9062ms、短稳全绿，持续 60 秒也保持 71 PASS（ready 7840ms、0 次掉线）。期间修掉 `pick_port` 只探 `127.0.0.1` 导致第二裁判选到已占端口的问题，以及租约/存档锁原子替换时的短暂读取空档。真实公网 TLS 抖动、八房以上并发和小时级长稳仍待压测。
6. **M4 部署与回滚**：部署、兼容和回滚手册已写入 [M4 上线手册](SCS联机-M4上线手册.md)；反向代理终止 TLS 的明文入口已实现并 `test_net_lobby_plain.gd` 8 PASS；`lobby_main` 可从 `publicCertPath` 读取 fullchain 并按 `publicPort`/`publicCommonName` 生成服务器信息。真实 Caddy + 正式证书、裁判端口统一 443、Linux RSS、Android 加入/后台切换仍未实测，手册已列为上线门槛。

## 提交边界

本轮联机改动涉及 `scripts/net/lobby_net.gd`、`scripts/net/lobby_service.gd`、`server/lobby_main.gd`、`scripts/net/wss_client.gd`、`scripts/net/direct_match.gd`、`scripts/net/match_launcher.gd`、`scripts/net/match_lease.gd`、`scripts/net/match_store.gd`、`tests/test_net_lobby_plain.gd`、`tests/test_net_lobby_lock.gd`、`tests/test_net_lobby_restart_active.gd`、`tests/test_net_lobby_reconnect.gd`、`tests/test_net_lobby_stress.gd`、`tests/test_net_backup_restore.gd`、`tests/test_net_long_weak.gd`、`tests/test_net_launcher.gd`、`docs/SCS联机-M4上线手册.md` 及本文档，未混入其他 UI 线改动；`_工作文件/` 探针与日志按约定不入库。
