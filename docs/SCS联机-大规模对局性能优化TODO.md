# SCS 联机大规模对局性能优化 TODO

对应方案：[SCS联机-大规模对局性能优化方案.md](SCS联机-大规模对局性能优化方案.md)

## 阶段 0：基线测量与压力用例
- [ ] 新建 `tests/test_net_stress_large.gd`，支持加载 FJ 5.3 / AFB 5.0 / INS 5.1 / INS 5.3
- [ ] 统计单步耗时、`snapshot()` 大小、`view` 大小、`committed` 字节、落盘量、`ViewMirror.apply` 耗时
- [ ] 模拟单回合 1000 步与 15 回合长局（含 AI 连续行动）
- [ ] profile 规则热点，登记高频全图扫描函数
- [x] 确认 `snapshot()` / `_capture_state()` 不含 undo_stack 与无界历史（压力用例断言 undo_in_snapshot=false、UNDO_LIMIT=24 裁剪生效）

## 阶段 1：裁判批处理与历史分离
- [x] `MatchSession.execute_batch(seat, commands[])`：批内逐条规则执行/回执，批边界统一投影/落盘/广播
- [x] 批级回滚（批开始一次快照），失败不留半修改
- [x] 协议能力位 `batchCommit` + 批 `committed` 的 `seqFrom/seqTo/baseSeq`
- [x] `ClientSession` 接受连续序号区间；决策/战斗/待选/阶段边界强制 flush
- [x] 撤销栈保持上限并评估紧凑逆操作；战报/专规历史字段确认有界
- [x] `MatchSession.pump_ai_batch(budget_ms)` 与 `DirectHost._pump_ai` 时间预算批处理
- [ ] 按 profile 结果优化规则热点（脏区/缓存/延迟结算；1000 步实测见第六批）

## 阶段 2：持久化与恢复改造
- [x] `NetMatchStore` 改为检查点 + 紧凑命令日志，滚动检查点保留 1–2 份并裁剪旧日志
- [x] `MatchSession.restore_from_snapshot` 共用恢复入口（本地 `resume` 与网页房主检查点共用）
- [ ] 状态哈希校验与有限尾部重放校验
- [x] 网页房主检查点异步上报 `/relay/hoststate`（压缩快照文本上限 2MB，节流 2s 仅变化时上报，失败退避不阻塞消息）
- [x] 离线席位 `needs_resync`：不堆积 committed，重连发最新 welcome
- [x] 中继房间队列/账本消息数与字节上限

## 阶段 3：视图增量与网络合并
- [x] HELLO `deltaView` 能力位；`MatchSession` 保存每席 `last_sent_seq/last_sent_view`
- [x] `viewPatch` 生成：`fields/deletedFields/units/removedUnits`，显式 set/delete
- [x] 补丁过大/基线不连续/撤回/补同步自动回退全量 `view`
- [x] `ClientSession` 应用补丁到浅拷贝，`view_stamp` 校验失败触发 resync
- [x] `ViewMirror.apply_delta()` 只更新变化单位与顶层字段
- [x] 发送端合并未发批次；决策/战斗/阶段变化/终局立即 flush（中继 outbox 已按条数/字符双上限合批，`test_net_relay_batch` 覆盖 413 拆批与顺序）
- [x] 客机 UI 节流刷新（10–15Hz），本席操作与决策边界立即刷新

## 阶段 4：网页大厅与中继账本统一持久化
- [x] `relay_lobby.mjs` 增加 `snapshot()/restore(data)`
- [x] `relay_server.mjs` 合并 `relayRooms + lobby` 单一原子账本，异步防抖单飞落盘
- [ ] 启动一致性对账（大厅 playing 无房、房无大厅记录）与席位离线重置
- [ ] 单实例子例约束文档化；多实例方案保留共享存储接口
- [ ] `lobby_service.gd` 与 `relay_lobby.mjs` 共享黄金用例

## 阶段 5A：网页房主刷新原房恢复
- [x] 浏览器 `localStorage` 保存房主身份，正常结束清理
- [x] 抽取 `restore_from_snapshot(snapshot)` 共用恢复入口
- [x] 刷新后读取身份 + `/relay/hoststate` 检查点，以原房原 key 接管中继房
- [x] 客机原续局凭证自动重连验证

## 阶段 5B/5C：后续规划（本轮不强制）
- [ ] 中继协调 `hostEpoch` 裁判接管 + 覆盖层快照 + AI 运行期重建
- [ ] Godot headless 裁判服务 WSS 化

## 验收
- [ ] 单回合 1000 步：`committed` 条数降到几十条级别
- [ ] 15 回合长局：内存/日志/账本有界，客机帧耗时稳定
- [ ] 5 万步后重连、崩溃恢复、掉线 5000 步队列、批边界 flush、旧客户端兼容用例通过
- [ ] 全量既有联机回归通过

## 本轮已落地（2027-01-01）
- [x] `tests/test_net_stress_large.gd`：支持 FJ 5.3 / AFB 5.0 / INS 5.1 / INS 5.3，测单步耗时、消息字节、落盘字节、snapshot/view 大小
- [x] 增量视图补丁：HELLO `deltaView`、每席 `last_sent_seq/last_sent_view`、`viewPatch`、超大/撤回/错基线自动回退全量；`tests/test_net_delta_view.gd`
- [x] 客机 `ClientSession` 浅拷贝应用补丁 + `view_stamp` 校验，累计视图变化；`ViewMirror.apply_delta()` 只搬运变化/移除单位；app 接入
- [x] `MatchSession.pump_ai_batch()` + `DirectHost._pump_ai` 时间预算批处理：AI 多步合并一次落盘/投影/广播
- [x] `NetMatchStore` 日志记录从每步完整 snapshot 改为紧凑增量补丁（旧格式兼容）；日志句柄持久打开，避免 Windows 每步重开文件约 8ms；载入后数字类型归一，恢复只从检查点应用有限日志补丁
- [x] 网页大厅+中继合并为单一原子账本 `scs-relay-rooms.json`：`relay_lobby.mjs` 新增 `snapshot()/restore()`，`relay_server.mjs` 统一落盘/加载，重启后大厅房间与席位凭证恢复；Node `tests/test_web_lobby_persist.mjs`
- [x] 局部回归：SCS `test_net_delta_view`、`test_net_slim_view`、`test_net_match_flow`、`test_net_backup_restore`、`test_net_crash_before_reply`、`test_net_store_failure`、`test_net_overlay`、`test_net_board`、`test_net_board_move`、`test_net_direct_autoreconnect`、`test_net_phase_lock`、`test_net_pve_ai`、`test_net_pve_fj_ai_axis`、`test_net_pve_flow`、`test_net_repeated_reject_pending`、`test_net_relay`、`test_net_relay_resume`、`test_net_relay_batch`、`test_net_web_lobby_multi`（Godot 61/0、Node 62/0）、`test_web_lobby_persist` 21/0；实际重启 relay_server 验证大厅房可恢复

### 第二批已落地（2027-01-01）
- [x] `NetMatchStore` 滚动检查点裁剪：写新检查点时只裁掉上一代检查点（`.prev`）已覆盖的日志，保留最近一段供回放；首代检查点区间不动，裁剪失败不影响检查点有效性；`tests/test_net_store_trim.gd` 19/0
- [x] 离线席位 `needs_resync`：掉线超宽限后清增量基线、不再生成/下发该席 committed；重连 welcome 清标记重建基线；`DirectHost` 巡检见中继席位回线后主动补 resync welcome；`tests/test_net_offline_resync.gd` 17/0
- [x] 中继队列上限：除条数上限 5000 外增加每方向 2MB 字符上限 `MAX_QUEUE_CHARS`，超限丢最旧保留最新；载入统一扣减/恢复记账；`tests/test_web_relay_queue_limit.mjs` 13/0
- [x] 既有联机回归：备份/崩溃恢复/存储失败/增量视图/直连重连/阶段锁定/网页内存裁判/大厅账本持久化均通过

### 第三批已落地（2027-01-01）
- [x] `MatchSession.restore_from_snapshot(snap, store, matchId)`：`resume` 改为复用；空快照/作品内容清单不一致明确拒绝；`tests/test_net_hoststate_resume.gd` 27/0
- [x] 中继 `/relay/hoststate`：`POST` 仅房主 key 可写、rev 递增、超 2MB 返回 413 且不覆盖旧检查点，支持 `{gzip}` 请求体；`GET` 读回 `{rev,savedAt,state}`；检查点随统一账本落盘/恢复；房主 leave 后检查点与客席队列保留，原房原 key 可重新接管；`tests/test_web_relay_hoststate.mjs` 28/0
- [x] `DirectHost` 中继房主节流 2s 异步上报压缩检查点（`build_host_state/encode_host_state/decode_host_state`，仅在 seq/游标变化时上报，失败退避不阻塞消息，超限不重试直到变化）；`start_relay` 支持 `continuation` 沿用原房间/原 key/原游标
- [x] `DirectMatch.resume_relay_host(host_doc, tree, origin)`：用检查点恢复会话并以原身份续开中继房主
- [x] 回归：`test_web_relay_queue_limit` 13/0、`test_web_lobby_persist` 21/0、`test_net_web_inmemory` 20/0、`test_net_offline_resync` 17/0、`test_net_store_trim` 19/0、`test_net_relay_resume` 17/0（本地 8787 中继）

### 第四批已落地（2027-01-01）
- [x] 网页房主刷新原房恢复（阶段 5A）：`DirectMatch.save_web_host_identity/load_web_host_identity/clear_web_host_identity`（localStorage 保存房间/双 key/matchId/席位，`_close_direct` 正常结束清理）；`DirectMatch.RelayHostResume` 异步 GET `/relay/hoststate`；`home` 启动自动恢复并切回网页联机页，失效码清理本地身份
- [x] `/relay/hoststate` GET 响应附带各客席在线快照 `peers/peerOnline`；续开房主据此在 `start_relay` 补建已认证伪连接并补发全量 welcome，客机无需先吃一次 NOT_JOINED
- [x] 集成回归 `tests/test_net_web_host_resume.gd` 28/0（本地 8787 中继）：刷新前客机指令同步 → 检查点上报 → 取回续开 → 原房/原 key/原序号恢复 → 客机自动拿回 welcome、光标及续局凭证重入均通；`tests/test_web_relay_hoststate.mjs` 32/0

### 第五批已落地（2027-01-01）
- [x] 客机 UI `_refresh()` 节流：`_process` 帧循环中的网络局面变化按 `NET_UI_REFRESH_MS = 80ms`（约 12.5Hz）合并，挂起后补刷一次；本席操作回执、补同步 welcome、待选/插入/炮击边界、拒绝回执、终局与 `_net_reset_view_cache` 仍立即刷新；手动 `_net_poll()`（非 `_process` 路径）保持立即刷新兼容既有调用；`tests/test_net_ui_refresh_throttle.gd` 12/0
- [x] 回归：`test_net_phase_lock`、`test_net_repeated_reject_pending`、`test_net_undo`、`test_net_ui_updates` 51/0、`test_net_move_ui` 43/0、`test_net_error_feedback` 4/0、`test_net_overlay`、`test_net_ui_clicks` 均通过

### 第六批已落地（2027-01-01）
- [x] `T_COMMAND_BATCH` 玩家批量事务：`Proto.T_COMMAND_BATCH`/`make_command_batch`、`MatchSession.execute_batch(seat, commands)` 批内逐条执行与回执、批边界一次落盘/投影/广播；任一条失败整批回滚（序号/局面/回执/撤销栈/空降/工程师结果全还原）；命中阶段/决策/终局/撤回边界立即截断并返回 `executed/remaining`；`committed` 带 `seqFrom/seqTo/batchCount/remaining`，增量补丁基线用批前序号；HELLO/welcome 宣告 `batchCommit` 能力位，`ClientSession.submit_batch()` + 连续区间校验（缺口仍重同步）；`DirectHost` 本机与中继入口放行 `command_batch`；`tests/test_net_command_batch.gd` 42/0（两条边界截断用例覆盖）
- [x] 边界/发送端合批核对：中继 outbox 按条数/字符双上限合批、413 拆批、决策/待选/阶段/终局立即 flush；`test_net_relay_batch` fails=0
- [x] 1000 步压测与有界校验（`tests/test_net_stress_large.gd --steps=1000 --store`）：FJ 5.3 均 12.49ms/步、写盘 652B/步、committed 平均 607 字符、snapshot=59326、view=69297；`undo_in_snapshot=false`、`undo_size=24`（上限 24）、`log_window=4`（200 行窗口有界）；铁幕仓库同项 12.47ms/步、507B/步、snapshot=65316、view=82594
- [x] 回归：`test_net_delta_view` 30/0、`test_net_slim_view` 0 失败、`test_net_web_inmemory` 20/0、`test_net_offline_resync` 17/0、`test_net_relay_batch` 0 失败、`test_net_phase_lock` 0 失败、`test_net_repeated_reject_pending` 0 失败、`test_net_undo` 0 失败、`test_net_ui_updates` 51/0

### 待继续（后续）
- [ ] 15 回合 / 5 万步长局压测（本次实测 1000 步 + 有界结构与日志/账本裁剪用例）与规则热点深度 profile 治理
- [ ] 状态哈希校验与有限尾部重放校验
- [ ] 中继协调 `hostEpoch` 裁判接管（5B）
