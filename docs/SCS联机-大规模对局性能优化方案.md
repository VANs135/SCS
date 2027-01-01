# SCS 联机大规模对局性能优化方案

状态：执行中（2027-01-01）

## 1. 目标与规模假设

按最坏情况设计，不按当前小剧本：

- 单回合可达上千步；
- 整局十几回合，累计数万到十万步；
- 4V4 多人同方、PVE（AI 连续行动）、网页中继与桌面直连全部覆盖；
- 承压剧本：
  - 四合一：`fallschirmjaeger` 5.3、`afb`（当前仓库仅有 5.0 唯一剧本，按大剧本承压）、`it-never-snows` 5.1 / 5.3；
  - 铁幕：`iron-curtain` 任意剧本（10.1–10.8）。

### 必须守住的不变量

1. 单步额外开销与对局总步数无关，禁止出现 O(步数²)。
2. 历史有界：撤销栈、回执、战报、命令日志、离线队列都有上限或分段裁剪，不无限进内存、快照、视图。
3. 步属于裁判：规则校验、seq、回执、撤销按步保留；视图构建、校验、落盘、广播、UI 刷新按批/帧合并。
4. 决策边界立即下发：战斗、待选、空袭窗口、增援选择、阶段切换、游戏结束、撤销、重同步不被批处理吞掉或延迟。
5. 协议兼容：新能力通过 HELLO 能力位协商，旧客户端继续走现有单步全量路径。

## 2. 现状瓶颈

| 层面 | 当前问题 |
|---|---|
| 裁判每步 | `MatchSession._handle_command/_handle_answer` 每步 `snapshot()` 深拷贝整份状态（含 `state._capture_state()` 全量 `unit_state.duplicate(true)`、战报窗口、专规状态），再 `_restore` 回滚；每步调用 `_persist()` 追加完整局面 |
| 持久化 | `NetMatchStore.append_commit` 每步写一份完整 snapshot（约 30KB+），数万步变成 GB 级写入；网页房主 `store=null` 完全无恢复 |
| 视图同步 | `_committed_for_seats` 每步为每个席位重建完整 `view`（`_view_base` 遍历全单位、`_view_base_with_suits` 再遍历、`_seat_view` 复制专规状态）；4V4 按席位放大 |
| 客机 | `ViewMirror.apply` 每批全量遍历单位并清缓存；`app` 每次 seq 变化触发整轮 `_refresh()` |
| 历史 | `GameState.undo_stack` 每条 push 存一份 `_capture_state()`（24 条上限，内存与 CPU 较重）；`_log_sent`/战报仅窗口化但需确认所有专规历史字段有界 |
| 大剧本规则 | 部分操作可能每步触发全图范围计算（补给、ZOC、控制、铁路、空中规划、AI 评估），需实测定位 |
| 房主单点 | 网页房主刷新/关页即失局，无裁判接管 |
| 网页账本 | `relay_lobby.mjs` 大厅房间账本纯内存，中继房账本在另一个文件；Node 重启等待室丢失；两套大厅实现有漂移风险 |

## 3. 总体架构

从“每步一份快照投影”改为：

> 事件日志 + 滚动检查点 + 批量视图投影

- 权威侧：当前 `GameState` + 紧凑命令日志 + 有界撤销/回执 + 定期检查点；
- 传输侧：按批（条数或时间预算）执行，按批下发 delta 视图补丁；
- 客户端：只维护当前状态投影，增量应用，UI 节流刷新；
- 恢复侧：最近检查点 + 有限尾部命令重放；重连只发最新视图，不补历史。

## 4. 分阶段实施

### 阶段 0：基线测量与压力用例

- 建立 `tests/test_net_stress_large.gd`：
  - 加载指定大剧本，模拟单回合 1000 步与多回合长局；
  - 记录每步/每批主机耗时、峰值内存、`committed` 条数、平均/峰值字节、落盘量、检查点大小、重连耗时、客机 apply/刷新次数；
  - 先确认 `snapshot()` 不含 undo_stack/完整历史（`_capture_state` 当前不含 undo_stack，需保持）。
- 用真实大剧本跑 profile，定位规则层高频全图扫描热点。

### 阶段 1：裁判批处理与历史分离

1. 批量命令事务：`T_COMMAND_BATCH` / `MatchSession.execute_batch(seat, commands[])`，批内逐条校验/执行/记回执/记撤销，批边界只做一次 `_refresh_decision`、视图、校验、落盘、广播；预算 32–64 条或 8–12ms。
2. 回滚：深拷贝快照从每步一次降为批开始一次；失败回滚整批或前移校验。
3. 协议：HELLO 声明 `batchCommit`；批 committed 带 `seqFrom/seqTo/baseSeq`；`ClientSession` 接受连续区间推进；遇到决策/战斗/待选/阶段边界截断 flush。
4. 历史有界：撤销栈保持 `UNDO_LIMIT`，并评估把 `_capture_state` 深拷贝改为紧凑逆操作；回执保持 200 条；战报环形缓冲/上限；确认所有专规历史账本有界。
5. AI 批处理：`DirectHost._pump_ai` / `MatchSession.pump_ai_batch(budget_ms)` 在时间预算内连续走多步，遇到边界停止，合并成一次批提交和广播。
6. 规则热点：基于 profile 对高频全图重算做脏区更新/缓存/延迟结算。

### 阶段 2：持久化与恢复改造

1. `NetMatchStore`：检查点 + 紧凑命令日志；检查点只在回合/阶段/决策边界或每 200–500 步滚动写入，保留最近 1–2 份；恢复只重放检查点后有限尾部并校验 `stateHash`。
2. 网页房主检查点：异步上报 `/relay/hoststate`（最新压缩检查点 + 有限尾部日志，上限 2–4MB，超出裁剪），不阻塞 WASM 主线程。
3. 离线席位：掉线/长期不轮询不再堆积逐条 committed，标记 `needs_resync` 只留最新 seq，重连发一次最新 welcome。
4. 中继房间队列与账本设消息数/字节上限。

### 阶段 3：视图增量与网络合并

1. HELLO 声明 `deltaView`；`MatchSession` 按席位保存 `last_sent_seq` / `last_sent_view`；每批生成显式 `viewPatch`（`fields/deletedFields/units/removedUnits`）。
2. 回退风险：无基线、`baseSeq` 不连续、撤回/补同步/席位字段大改、补丁体积超阈值时直接发全量 `view`。
3. 客机：`ClientSession` 应用补丁到浅拷贝并校验 `view_stamp`，不一致触发 `request_resync()`；新增 `ViewMirror.apply_delta()` 只搬运变化单位与顶层字段。
4. 发送合并：上一批未发完时合并为最新补丁，日志/fx 拼接，决策/战斗/阶段变化/终局立即 flush。
5. 客机刷新节流：远程/AI 更新按 10–15Hz 合并刷新；自己的提交、待选/战斗、阶段切换、welcome/resync 立即刷新。

### 阶段 4：网页大厅与中继账本统一持久化

1. `relay_lobby.mjs` 增加 `snapshot()/restore(data)`；`relay_server.mjs` 把 `relayRooms + lobby` 合成单一原子账本文件，沿用异步 `writeFile + rename` + 防抖 + 单飞补写。
2. 启动恢复一致性对账：大厅 playing 但中继房缺失 → 退回可重开/可重连；中继房在无大厅记录 → 保留对局房；加载后席位置离线并刷新房间时间，靠 rejoin 回席。
3. 多实例约束：默认单实例/粘性路由；若需横向扩容则迁共享存储（Redis/Postgres/对象存储）并沿用 rev 乐观锁。
4. 为 `lobby_service.gd` 与 `relay_lobby.mjs` 补共享黄金用例，防协议漂移。

### 阶段 5A：网页房主刷新原房恢复

1. 浏览器 `localStorage` 保存房主身份 `room / hostKey / guestKeys / matchId / workId / scenarioId`。
2. 把 `MatchSession.resume()` 恢复逻辑抽成 `restore_from_snapshot(snapshot)`，桌面读文件与网页读中继检查点共用。
3. 刷新后读身份 + 拉 `/relay/hoststate` 检查点恢复会话，用原房号/key 接管中继房继续轮询；客机沿用现有续局凭证自动重连。

### 阶段 5B/5C：裁判接管与独立裁判（后续）

- 5B：中继协调的 `hostEpoch` 接管（房主超时后由下一在线席位接管，覆盖层快照纳入检查点，AI 运行期重建）。
- 5C：Godot headless 裁判服务通过 WSS 提供权威，用于彻底解除房主单点与作弊面。

## 5. 验收指标

- 单回合 1000 步：`committed` 条数降到几十条级别；主机单批投影/补丁/校验 10–15ms 内。
- 15 回合 / 5 万步：内存不随回合数持续增长；日志/账本不随总步数无限增长；客机帧耗时与刷新次数有界。
- 5 万步后重连：只拉一次最新视图，耗时与总步数无关。
- 崩溃恢复/接管：只重放最近检查点后的有限日志，状态哈希校验通过。
- 掉线期间房主跑 5000 步：离线席位队列不积压历史消息。
- 批中间触发战斗/待选/空袭/增援/阶段切换立即 flush；批内失败不留半修改状态；旧客户端单步全量兼容。
- 网页 Node 单实例重启后等待室、房间、席位凭证与邀请可恢复；网页房主刷新可回原房原席。
