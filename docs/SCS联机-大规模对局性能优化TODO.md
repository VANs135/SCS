# SCS 联机大规模对局性能优化 TODO

对应方案：[SCS联机-大规模对局性能优化方案.md](SCS联机-大规模对局性能优化方案.md)

## 阶段 0：基线测量与压力用例
- [ ] 新建 `tests/test_net_stress_large.gd`，支持加载 FJ 5.3 / AFB 5.0 / INS 5.1 / INS 5.3
- [ ] 统计单步耗时、`snapshot()` 大小、`view` 大小、`committed` 字节、落盘量、`ViewMirror.apply` 耗时
- [ ] 模拟单回合 1000 步与 15 回合长局（含 AI 连续行动）
- [ ] profile 规则热点，登记高频全图扫描函数
- [ ] 确认 `snapshot()` / `_capture_state()` 不含 undo_stack 与无界历史

## 阶段 1：裁判批处理与历史分离
- [ ] `MatchSession.execute_batch(seat, commands[])`：批内逐条规则执行/回执，批边界统一投影/落盘/广播
- [ ] 批级回滚（批开始一次快照），失败不留半修改
- [ ] 协议能力位 `batchCommit` + 批 `committed` 的 `seqFrom/seqTo/baseSeq`
- [ ] `ClientSession` 接受连续序号区间；决策/战斗/待选/阶段边界强制 flush
- [ ] 撤销栈保持上限并评估紧凑逆操作；战报/专规历史字段确认有界
- [ ] `MatchSession.pump_ai_batch(budget_ms)` 与 `DirectHost._pump_ai` 时间预算批处理
- [ ] 按 profile 结果优化规则热点（脏区/缓存/延迟结算）

## 阶段 2：持久化与恢复改造
- [x] `NetMatchStore` 改为检查点 + 紧凑命令日志，滚动检查点保留 1–2 份并裁剪旧日志
- [ ] `MatchSession.resume` / `restore_from_snapshot` 支持“检查点 + 有限日志重放 + 状态哈希校验”
- [ ] 网页房主检查点异步上报 `/relay/hoststate`（最新压缩检查点 + 有限尾部，上限 2–4MB）
- [x] 离线席位 `needs_resync`：不堆积 committed，重连发最新 welcome
- [x] 中继房间队列/账本消息数与字节上限

## 阶段 3：视图增量与网络合并
- [ ] HELLO `deltaView` 能力位；`MatchSession` 保存每席 `last_sent_seq/last_sent_view`
- [ ] `viewPatch` 生成：`fields/deletedFields/units/removedUnits`，显式 set/delete
- [ ] 补丁过大/基线不连续/撤回/补同步自动回退全量 `view`
- [ ] `ClientSession` 应用补丁到浅拷贝，`view_stamp` 校验失败触发 resync
- [ ] `ViewMirror.apply_delta()` 只更新变化单位与顶层字段
- [ ] 发送端合并未发批次；决策/战斗/阶段变化/终局立即 flush
- [ ] 客机 UI 节流刷新（10–15Hz），本席操作与决策边界立即刷新

## 阶段 4：网页大厅与中继账本统一持久化
- [ ] `relay_lobby.mjs` 增加 `snapshot()/restore(data)`
- [ ] `relay_server.mjs` 合并 `relayRooms + lobby` 单一原子账本，异步防抖单飞落盘
- [ ] 启动一致性对账（大厅 playing 无房、房无大厅记录）与席位离线重置
- [ ] 单实例子例约束文档化；多实例方案保留共享存储接口
- [ ] `lobby_service.gd` 与 `relay_lobby.mjs` 共享黄金用例

## 阶段 5A：网页房主刷新原房恢复
- [ ] 浏览器 `localStorage` 保存房主身份，正常结束清理
- [ ] 抽取 `restore_from_snapshot(snapshot)` 共用恢复入口
- [ ] 刷新后读取身份 + `/relay/hoststate` 检查点，以原房原 key 接管中继房
- [ ] 客机原续局凭证自动重连验证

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

### 待继续（下一批）
- [ ] `T_COMMAND_BATCH` 面向玩家/批量命令的批事务与协议区间 seq（目前只有 AI 批处理）
- [ ] 网页 `/relay/hoststate` 异步检查点、`restore_from_snapshot` 共用恢复入口
- [ ] 网页房主刷新原房恢复（阶段 5A）与裁判接管（5B）
- [ ] 客机 UI `_refresh()` 节流、发送端普适合并
- [ ] 15 回合 / 5 万步长局压测与规则热点 profile 治理
