# SCS 联机验收记录

本文件按《SCS联机-待办清单.md》第 1 节的 8 步口径记录每个剧本的验收结果。只记录实际跑过的证据，未跑过的步骤明确写“未覆盖”。

## 2026-12-15 FJ 5.1 双端大厅、空运点击与裁判重启热重连

用两套真实 `home.tscn` 菜单和两套 `main.tscn` 盘面，经真实 `lobby_net` 建房/入席/准备/开局，裁判为真实 `DirectHost`：

- 房主执轴心、客机执盟军，等待室确认作品 `fallschirmjaeger`、剧本 `5.1`；FJ 5.1 从上一夜重整开始，轴心连续结束两次阶段后进入空降阶段。
- 轴心房主从空降名册选一枚算子、选入场方式，再点盘面落点发 `air_plan`；裁判账本记单后，本机自动选中同一排下一枚，再点落点连续安排第二单，不用回名册重选；最后点 `air_plan_resolve` 结算。盟军客机全程看不到轴心的规划窗和订单，只在轮到自己时收到防空待选。
- 关闭旧裁判后从同一存档 `resume_host`，大厅 `attach_restarted` 换上新的本席邀请；客机自动热重连，回到 b 席、原序号，盟军公开账本和轴心待选都保留。
- `tests/test_net_lobby_fj_5_1.gd` 44 条断言 0 失败（连续两单 + 自动选中下一枚 + 轴心不夹带盟军防空待选）。终局界面记录已补（`test_net_game_over_ui`），FJ 5.2/5.3 的验收见后续章节。

**本轮发现并修复：大厅把 FJ 对手阵营硬配成 `soviet`**。FJ 的 `side_ids()` 是 `axis/allied`，但 `lobby_service._other_side("axis")` 对所有作品都返回 `soviet`，建房时客席因此拿到一个 FJ 不存在的阵营；客机盘面 `local_side` 与单位/待选归属对不上。现在建房、换作品、换边提议统一按作品 `side_ids()` 取另一方，非法阵营直接 `BAD_SIDE`；等待室换边也用作品阵营。FJ 双端测试 39 条断言 0 失败，其中新增“FJ 拒绝苏军阵营”“客机阵营属于 FJ”两项；大厅服务 128 条、等待室 UI 0 失败。

**本轮发现并修复：心跳 `pong` 被席位校验误踢**。裁判给已认证连接发 `ping` 后，客户端回的 `pong` 只有 `matchId`/`seq`，不带席位；`DirectHost` 原先先做“消息席位 == 连接席位”校验，导致每个空闲局在第一次心跳回执时被 `ERR_WRONG_SEAT` 断线。FJ 5.1 双端测试在空降阶段稳定复现“席位与连接不符”。修复为`pong` 在席位校验前直接返回；`tests/test_net_heartbeat.gd` 增加“心跳回执未被判席位不符”“心跳期间连接未断开”两条断言，13 条断言 0 失败。该缺陷影响所有作品，不只 FJ。

## 2026-12-15 INS 5.4 双端大厅、空投点击与裁判重启热重连

用两套真实 `home.tscn` 菜单和两套 `main.tscn` 盘面，经真实 `lobby_net` 建房/入席/准备/开局，裁判为真实 `DirectHost`：

- 房主执德军、客机执盟军，等待室确认作品 `it-never-snows`、剧本 `5.4`、双方席位；双方在盘面完成初设确认后进入空投阶段。
- 盟军客机从顶栏打开历史空投窗，用真实指针点 `air_list` 里的算子格，再点历史落点发 `air_drop`；德军房主看不到盟军空投名册。
- 关闭旧裁判后从同一存档 `resume_host`，大厅 `attach_restarted` 换上新的本席邀请；客机在原局内自动热重连，回到 b 席、原序号，已投名册和滑翔机待选都保留。
- `tests/test_net_lobby_ins_5_4.gd` 38 条断言 0 失败。终局界面记录仍未跑，真实跨进程双客户端仍按 8 步口径待补。

**更新后整局回归**：最新 INS 补给/增援/桥修正之后重跑 `tests/test_net_accept_ins_5_4.gd`，134 条断言 0 失败（177 阶段、37 次投送、18 次滑翔机修正、59 次待选、291 个序号，中途/终局恢复摘要一致）；`tests/test_net_ins_airdrop.gd` 42 条、`tests/test_net_ins_airdrop_ui.gd` 16 条均 0 失败。

**本轮发现并修复：64 位种子在 JSON 中丢精度**。大厅随机种子可能超过 2^53（实测 `-4918952815733305330` 读回变成 `-4918952815733305344`），检查点摘要因此失配，裁判第一条命令就报“存档检查点缺失”，初设确认和空投全部被卡住；固定种子 5401 的验收测试掩盖了这个问题。`MatchSession` 现在把 `seedValue` 按字符串写入快照和 `_capture_state()`，恢复时用 `int(str(...))` 兼容旧存档。`tests/test_net_seed_roundtrip.gd` 9 条断言 0 失败。

## 2026-12-15 FJ 5.1 空运规划联机（首片）

### 实现

- `scripts/net/net_caps.gd`：FJ 当时只放 5.1，5.2/5.3 继续由 `scenario_gate` 挡住；5.2/5.3 后续在同日下节开放。
- `scripts/net/airdrop_net.gd`：FJ 与 INS 分流；FJ 支持 `air_plan`、`air_plan_cancel`、`air_plan_historical`、`air_plan_resolve`、`air_choice`。轴心提交 Ju-52 分单并结算；结算后按待选归属作答：防空归盟军，飘散/地形损失归轴心。
- `scripts/net/protocol.gd`：新增五条命令及载荷白名单/类型校验。
- `scripts/net/match_session.gd`：`air_choice` 不按 `active_side` 一刀切，改用 `NetAirdrop.side_can_act()` 判断当前待选归属；命令分派接入 FJ。
- `scripts/net/view_mirror.gd`：客机镜像 `vp_ledger["airlift"]`；轴心拿完整订单与余量，盟军只拿公开损耗和轮到自己作答的防空待选。
- `scripts/app.gd`：FJ 规划面板的结算、历史落点、取消、飘散/地形损失、防空放弃与盘面点格全部改走裁判，不再本地排队。

### 测试

`tests/test_net_fj_airdrop.gd` 37 条断言 0 失败，`tests/test_net_fj_airdrop_ui.gd` 15 条断言 0 失败，覆盖：

- FJ 5.1 开放，5.2/5.3 当时仍挡（下节已开）；
- 轴心视图有完整订单与余量，盟军视图无订单；轴心账本不夹带盟军防空待选；
- 盟军不能提交 `air_plan`；
- 轴心安排 Ju-52、推进序号、裁判记单；
- 结算后出现待选；非作答方被拒、作答方被接受；
- 防空待选归盟军、飘散待选归轴心的 `side_can_act` 门禁；
- 客机 `ViewMirror` 恢复轴心订单/余量、盟军公开账本；
- UI 空运窗/防空窗不被联机收尾无条件隐藏，盘面点格、结算、历史落点、放弃防空都发到裁判。

回归：`test_net_ins_airdrop.gd` 42 条、`test_net_lobby_service.gd` 128 条、`test_net_home_direct.gd` 22 条、`test_net_ui_clicks.gd` 56 条、`test_fj_air_window.gd` 12 条均 0 失败。

### 整局与直连

- `tests/test_net_accept_fj_5_1.gd` 31 条断言 0 失败：从开局推进到第 3 回合终局，47 个阶段、3 次空运结算、3 次空降待选；每回合轴心提交两单 Ju-52 后结算，防空/飘散/地形损失按 `pending.side` 归属作答；第 2 回合做一次中途恢复，终局再做一次全量恢复，前后 `state` 摘要一致。
- `tests/test_net_fj_direct.gd` 7 条断言 0 失败：FJ 5.1 经 `NetCaps` 入口直连建房、客机入席、房主结束阶段后客机序号与阶段同步。

### 未覆盖

真实双客户端 UI 点击、大厅建房、断线重连和终局界面记录当时尚未跑；防空/地形损失的 UI 按钮由 `test_net_fj_airdrop_ui.gd` 覆盖到入口。双端大厅/空运点击/重连已在文首 2026-12-15 节补齐；终局界面记录仍待补。5.2/5.3 的裁判会话见下节。

## 2026-12-15 FJ 5.2 / 5.3 裁判会话整局

- `tests/test_net_accept_fj_5_2.gd` 65 条断言 0 失败：10 回合、165 阶段、8 次空运结算、22 次待选；中途与终局恢复摘要一致。覆盖机场空运、条件空运、机场补给站、防空和超堆叠。
- `tests/test_net_accept_fj_5_3.gd` 109 条断言 0 失败：15 回合、245 阶段、11 次空运结算、57 次待选；中途与终局恢复摘要一致。覆盖水上飞机、体育场/村庄特殊伞降、条件空运、机场补给站和超堆叠。
- `NetCaps` 已放 FJ 5.1/5.2/5.3；`test_net_fj_airdrop.gd` 与 `test_net_ins_airdrop.gd` 的门禁断言同步改为开放。
- 未覆盖：5.2/5.3 的机场/条件空运、水上飞机、特殊伞降在真实盘面上的 UI 画面与终局记录。

**双端大厅与热重连**：`tests/test_net_lobby_fj_5_2.gd`、`tests/test_net_lobby_fj_5_3.gd` 各 39 条断言 0 失败。两套真实 `home.tscn`/`main.tscn` 经真实大厅建房，确认等待室客席为 `allied`（不是苏军），轴心从名册选一枚算子、点盘面落点发 `air_plan` 并结算一单 Ju-52，盟军看不到轴心规划窗；关裁判、同存档 `resume_host`、大厅换新邀请后，客机自动回到 b 席和原序号，公开账本与轴心待选保留。两条测试覆盖的是大厅/空运入口/重连链路，5.2 的机场空运、5.3 的水上飞机与特殊伞降仍以裁判会话整局为准。

## 2026-12-14 罗斯托夫 2.1–2.4、AFB 5.0（裁判会话层）

### 方法

- 用真实 `MatchSession` + 真实 `NetMatchStore`（真实写盘）跑完整剧本，不绕过裁判。
- 每个剧本从开局推进到终局：逐阶段 `end_phase`，逐个答复增援、超堆叠、爆桥待选。
- 终局后核对 VP、存档序号，再用 `MatchSession.resume` 从磁盘恢复，比对恢复前后的状态摘要。
- 不投骰打战斗：本轮的移动/战斗/炮击/空袭由既有命令层用例覆盖（见下），本记录只证明剧本级回合推进、待选清理、终局与存档恢复。

### 结果

| 剧本 | 阶段数 | 待选答复 | 最终序号 | 终局 VP | 存档恢复 | 结论 |
|---|---|---|---|---|---|---|
| 罗斯托夫 2.1 | 174 | 36 | 210 | -8，苏军决定性胜利 | 摘要一致 | 通过（14 条断言） |
| 罗斯托夫 2.2 | 50 | 12 | 62 | -1，苏军胜利 | 摘要一致 | 通过（14 条断言） |
| 罗斯托夫 2.3 | 102 | 12 | 114 | 11，平局 | 摘要一致 | 通过（14 条断言） |
| 罗斯托夫 2.4 | 52 | 0 | 52 | 43，德军决定性胜利 | 摘要一致 | 通过（14 条断言） |
| AFB 5.0 | 90 | 18 | 109 | 40，苏军决定性胜利 | 摘要一致 | 通过（17 条断言） |

汇总：罗斯托夫 56 条断言 0 失败；AFB 17 条断言 0 失败。命令：

```
godot --headless --path E:\Project_SCS\SCS --script res://tests/test_net_accept_rostov.gd
godot --headless --path E:\Project_SCS\SCS --script res://tests/test_net_accept_afb.gd
```

AFB 5.0 的 13 组锚点初设只需双方确认；18 次待选全部是超堆叠（不移动时每个阶段末都要处理），不走 `w/i` 交互落位——`w/i` 落位由 `test_net_setup.gd` 单独覆盖。

### 真实大厅进程按剧本开局

用真实 `server/lobby_main.gd` + 5 个真实 `match_main` 进程，各开一局，客机经大厅取邀请后连真实裁判到 ready：

| 剧本 | 裁判 pid | 裁判端口 | 结果 |
|---|---|---|---|
| 罗斯托夫 2.1 | 22344 | 7990 | ready |
| 罗斯托夫 2.2 | 8108 | 7991 | ready |
| 罗斯托夫 2.3 | 23580 | 7992 | ready |
| 罗斯托夫 2.4 | 3304 | 7993 | ready |
| AFB 5.0 | 16828 | 7994 | ready |

79 条断言 0 失败，五局同时冷启动到全部入席 16.6 秒。

注意：探针最后强杀大厅进程，5 个裁判变成孤儿进程，`OS.kill` 从探针进程杀不掉，需按命令行外部清理。`match_main` 只续租、不监视大厅，强杀大厅后裁判会一直占端口和存档锁；正式部署停大厅要走服务管理器的优雅停止并确认子裁判退出，已单列为待办 P0-10。

### 既有命令层覆盖（同一仓库，本轮复跑）

| 测试 | 结果 | 覆盖内容 |
|---|---|---|
| `test_net_full_scenario.gd` | 113 通过 0 失败 | 罗斯托夫 2.2 全四回合推进、增援、终局、长局存档 |
| `test_net_backup_restore.gd` | 21 通过 0 失败 | 中途备份与恢复 |
| `test_net_crash_before_reply.gd` | 18 通过 0 失败 | 回执前崩溃恢复 |
| `test_net_store_failure.gd` | 17 通过 0 失败 | 写盘失败与日志截尾 |
| `test_net_match_store_lock.gd` | 10 通过 0 失败 | 存档锁接管 |

### 未覆盖

- 真实鼠标点击已在下一节由 `test_net_ui_clicks.gd` 覆盖（假席位、真实指针事件），不再列为缺口。
- 真实大厅按剧本开局已在上一节补跑（2.1/2.2/2.3/2.4/5.0 各一局）。
- 跨平台（Android）与公网链路未验证。

## 2026-12-15 P0-7 盘面待选窗真实点击

`tests/test_net_ui_clicks.gd` 用 `FakeClient`/`FakeGuest` 建联机覆盖层，按下/抬起分帧推入真实指针事件，逐类点过十种窗口，**10/10 通过、0 失败**：

| 窗口 | 点到的控件 | 负载 |
|---|---|---|
| 初设（AFB 5.0） | 结束阶段 | `setup_confirm` |
| 炮击 | 候选行 + “确认炮击” | `{"target":"28.10","units":["C005"]}` |
| 空袭 | “投入 1 枚” | `{"target":"A.5.26",...}` |
| 战斗损失 | 撤退 2 格 + 单位 1 点 | `{"steps":2,"units":["C004"]}` |
| 撤退逐格 | 默认落点 | `{"paths":{...}}` |
| 撤退折损 | 两枚各 1 点 | `order` 长度 2 |
| 推进 | 单位行 | `{"units":["D1"]}` |
| 超堆叠 | 单位行 | `{"units":["E1"]}` |
| 爆桥 | 确认 | `{"blow":true}` |
| 增援 | 第 4 项入场 | `{"index":3,"action":"enter"}` |
| 炮击减损 | 第一枚 | `{"unit":"F1"}` |

**本轮修出的真实 UI 缺陷**：空袭点名窗 `air_pick_window` 的高度全靠 `reset_size()`，而内部的 `ScrollContainer` 不把内容高度传给父容器，窗口只算出 40px 高；“投入 N 枚”按钮落在窗外，实际点不到。改为按行数显式给高度（`40 + 行数×24 + 10`，上限 240）。修复前该窗只有标题可点，AFB 5.0 的空袭点名在真机上无法完成。

**测试方法注意**：同一测试进程里挂两个 `Main`（罗斯托夫与 AFB）时，后加入的实例会盖住前一个；真实一局只有一个 `Main`，测试在点每个实例前用 `root.move_child(实例, -1)` 提层。`OptionButton` 在无头模式点不中弹出项，下拉档位用 `select()` + `item_selected` 注入，确认按钮仍走真实指针。

**补修（12/15）**：非行动方点敌格时，`_select_barrage_target` 仍会列出 `active_side` 的炮兵并打开面板，玩家能选炮并发出必然被裁判拒绝的 `barrage`。已在入口加 `_side_can_see(active_side)` 门禁，单击/双击两条路径同时覆盖；回归断言加到 `test_net_ui_clicks.gd`（对手点同一目标后面板不显示、候选为空、目标为空）。

## 本轮发现的缺陷

**长局写盘放大**：`NetMatchStore.append_commit()` 每次提交前调用 `load_latest()` 重读整份日志，写完后又把整份日志读回来做尾部校验。每条记录是完整局面（罗斯托夫 2.1 约 29 KB），日志在 180 个命令后到 9 MB，于是每个命令的耗时随局长线性增长，2.1 单剧本 5 分钟未跑完。

修复：

- `_prepare_log_for_append()` 加内存快路径：本进程刚写完、文件长度未变就直接通过；每 50 次仍做一次完整校验。
- 写后校验改为只读回最后一条记录（按字节定位），不再读整份文件。
- `repair_log()` 截尾后清空快路径缓存，强制下次完整校验。

修复后 2.1–2.4 四个剧本合计 378 个阶段、60 个待选在 143 秒内跑完（修复前 2.1 单剧本超过 5 分钟未完成）。追加单条记录稳定在约 30 ms，不再随日志增长。

## 2026-12-15 插入对方行动的炮击/轰炸核对

结论：**两作都没有“炮兵插入对方回合”的规则；罗斯托夫只有德军空袭可以插入。**

- **ROS 1.6a**：苏军只能在（双方共用的）炮击阶段进行炮兵弹幕与空袭；德军可在**其玩家回合内**的两个炮击阶段（`preBarrage` 与 `barrage`）进行炮兵弹幕。原文括注明确“德军在其玩家回合有两个炮击阶段，苏军只有一个”，所以炮兵不能插入对方回合。
- **ROS 1.6b**：德军空袭可在**苏军或德军**的炮击、移动、进击阶段任意时点进行，并可打断正在宣布炮击、尚未执行的苏军炮兵。这是“轰炸插入”，不是炮兵插入。
- **AFB 1.9**：AFB 没有炮击阶段；空袭只能在己方移动阶段使用，德军另可在己方进击阶段使用；没有插入对方行动的规则。

因此 `_select_barrage_target` 的席位门禁只拦炮兵面板，不拦 1.6b 空袭：空袭走顶栏 `air_chip` → `_air_mode` → `air_strike`，不经过炮击面板；裁判 `match_session.gd` 对 `air_strike` 单独放行打断方。

探针验证（`_工作文件/probe_rostov_interrupt.gd`，罗斯托夫 2.2）：苏军移动阶段给德军 3 枚空袭后，德军 `air_strike` 被接受；同一阶段德军 `barrage` 被 `ERR_WRONG_SEAT` 拒绝。8 条断言 0 失败。

遗留差异：联机 `barrage` 是“宣布 + 立即逐门结算”的单个命令，德军无法在苏军**已宣布炮击、尚未掷骰**的瞬间插入空袭；目前只能在苏军开火前用顶栏空袭。严格按 ROS 1.6b，这个反应窗口尚未实现，属既有交互限制，不是本次门禁引入。

## 2026-12-15 罗斯托夫 1.6b 空袭插入锁实现

按专规把“德军点空军栏 → 打断苏军 → 点对方堆叠空袭 → 归还行动权”做成真实联机交互，不再只是允许 `air_strike` 越席。

**协议与裁判**：

- `protocol.gd` 新增 `air_interrupt_begin` / `air_interrupt_end`，均为空载荷。
- `match_session.gd` 新增 `interrupt = {"side","kind","turn","phase"}`；插入态下除插入方的 `air_strike` 与 `air_interrupt_end` 外，所有命令（含原行动方 `end_phase`、`move`、`barrage`）返回 `ERR_ILLEGAL`。
- 插入命令走 `_apply_command` 正常提交链，推进 `seq`、落盘并广播 `view.interrupt`；此前“提前 return”会导致客户端收不到插入态、也无法持久化，已修。
- `_do_air_strike` 末尾检查额度，空袭用完自动放开插入；`snapshot/restore` 保存恢复，崩溃恢复 `resume` 清空插入态，避免永久锁死。

**客户端**：

- 德军在苏军阶段点 `air_chip`，先发 `air_interrupt_begin`，确认 `_net_interrupt.side == axis` 后才进空袭模式；苏军席位同时锁盘、锁结束按钮并显示“德军插入空袭（1.6b）”。
- 德军点对方堆叠打开点名窗，投入后发 `air_strike`，再补 `air_interrupt_end`；直接点“结束”也会结束插入而不是向苏军回合发 `end_phase`。
- 德军插入期间结束按钮保持可点，苏军席位禁用；这些都在真实指针测试里点过。

**回归**：

- `tests/test_net_air_interrupt.gd`：18 断言 0 失败。覆盖苏军不能自开插入、德军 begin 推进序号并下发视图、苏军命令不推进序号、空袭接受、额度未用完保持、双方不能越权 end、德军 end 后苏军恢复、额度用完自动放开。
- `tests/test_net_ui_air_interrupt.gd`：23 断言 0 失败。真实 `main.tscn`，真实指针点空军栏与结束按钮、点敌堆叠开点名窗；点名窗按 1.9b 卡片化 UI 校验（点 `_air_pick_cards` 首卡 → 点 `air_pick_fire` 投入），再点结束按钮放弃剩余空袭；覆盖苏军席位锁盘与结束按钮禁用。
- 既有回归：`test_net_air_strike` 全 PASS，`test_net_full_scenario` 113/0，`test_net_accept_rostov` 56/0，`test_net_accept_afb` 17/0。

**未做**：炮兵“宣布后、掷骰前”被空袭打断的反应窗；当前 `barrage` 原子结算，仍按上文遗留差异处理。

## 2026-12-15 联机选作品与剧本入口

联机不能沿用单机页的“上次选择”，两条入口都必须在建房前明确选局。

- **服务器大厅**：多人游戏 → 联机大厅 → 连接大厅 → 创建房间。建房页只收房名与公开范围，先用默认作品/剧本/阵营落桌；进入等待室后由房主选作品、剧本和阵营，改作品会同时提交该作品的默认剧本与内容摘要，改动清空双方准备。房主可一直改到开局前。
- **好友直连**：多人游戏 → 好友直连。原先没有选择器，创建时会静默沿用单机页残留的作品/剧本或落到罗斯托夫默认剧本；现已补“作品”“剧本”两个下拉，创建前必须确认，选择会随邀请一起下发，客机自动校验同版本。直连页底部状态会显示“作品 · 剧本”，客机入席后也显示邀请里的同一选局。
- **防止下拉自毁**：作品下拉的 `item_selected` 原先同步 `_render()`，会在信号处理中释放正在发信号的 `OptionButton`；已改为 `call_deferred("_render")`，等待室改剧本同样延后重建。

回归：`test_net_home_direct.gd` 补直连作品/剧本下拉与邀请钉住断言；`test_net_server_ui.gd` 当时补的是建房页下拉，12/15 后已迁到等待室，见下一节。两测试均 0 失败。

## 2026-12-15 等待室选作品、剧本、阵营

按“建房后房主配置”的口径，把大厅建房页的作品/剧本/阵营三组选择挪进等待室。

- **建房页面**：只保留房名、公开范围和“建桌默认”提示；默认作品/剧本/阵营仍先写到房间，避免 create 请求缺字段。点击创建后直接进入等待室。
- **等待室房主**：顶部并排 `WaitWorkOpt`、`WaitScenarioOpt`、`WaitSideOpt`。换作品时自动取该作品的 `defaultScenario`（不可玩时退首个 `playable`），并校验旧阵营在新作品中是否合法；换作品/剧本同时提交 `workId`、`scenarioId`、`contentDigest`，换阵营只提交 `hostSide`。所有改动推进 `rev` 并清空双方准备。
- **等待室客机**：只读显示当前作品、剧本和本方阵营；房主改动后随 `room` 刷新。
- **服务端**：`update_room` 新增 `workId` 支持；只改作品不带剧本/摘要返回 `BAD_CONFIG`；作品与剧本写入时两席 `contentDigest` 一起换掉，防止开局同版校验仍拿旧摘要。
- **阵营**：按作品 `sideNames` 显示，罗斯托夫/AFB 为德军/苏军，INS 为盟军/德军，FJ 为德军/盟军。

回归：

- `test_net_lobby_service.gd`：107 断言 0 失败，新增“改作品必须带剧本与摘要”“换作品后两席摘要更新”“换作品清空准备”。
- `test_net_server_ui.gd`：0 失败，覆盖建房页不再放作品/剧本下拉、等待室三个选择器、房主换到 AFB 5.0、客机同步看到、换回罗斯托夫默认 2.4、换边与改剧本仍正常。
- `test_net_home_direct.gd`、`test_home_menu.gd`、`test_net_lobby_match.gd`：均 0 失败。

## 2026-12-15 等待室换边需对方同意

已有人入席后，房主换边不再立即生效，改为提议—回应，避免房主单方改掉客席阵营。

- **服务端**：`update_room` 在“纯换边且客席已入席”时写入 `swapProposal`（含双方目标阵营），只推进 `rev`，不落实际阵营、不清准备；新增 `reply_side`，仅客席可回应，同意才落两席阵营并清准备，拒绝只撤提议；同意与拒绝都推进 `rev`。提议未决时 `start_match` 返回 `SIDE_PENDING`。改作品/剧本的重配仍可直接带阵营应用，供建房后先选局使用。
- **客户端**：等待室显示“房主提议换边，等待对方同意”，房主有“取消提议”；客席看到“同意/拒绝”。取消通过提交当前阵营清掉提议，不重置准备。客席席位未入席时仍按原来的直接换边处理。
- **测试**：`test_net_lobby_service.gd` 覆盖提议不改阵营、客席不能代答、同意生效、拒绝只撤提议、提议未决不能开局、取消不重置准备；`test_net_server_ui.gd` 覆盖房主提议、取消、重新提议、客席同意与界面按钮。当前分别为 128/0 与 FAILS 0。
- **回归**：`test_net_home_direct`、`test_home_menu`、`test_net_lobby_match`、`test_net_lobby_plain`、`test_net_lobby_multi` 均 0 失败。

## 2026-12-15 INS 5.4 历史空投联机（FJ/INS 分流）

按“FJ 与 INS 空降不是一套流程”拆开，先只放 INS 5.4 历史落点；FJ 的 Ju-52 空运规划、防空/飘散应答，以及 INS 需要 DZ/LZ 放置的剧本当时继续挡在入口。FJ 5.1–5.3 随后在同日下节开放。

- **能力门禁**：新增 `scripts/net/net_caps.gd`。`air_mode()` 把 FJ 标成 `fj_planning`、INS 标成 `ins_historical`；`scenario_gate()` 当时只放 INS 5.4，FJ 全挡、INS 其余剧本按 DZ/LZ 未接入挡；后续已按 FJ 5.1–5.3 放开。首页直连、大厅建房/改房/开局、裁判 `setup_new` 四处复用同一张表。
- **裁判适配**：新增 `scripts/net/airdrop_net.gd`。`air_drop` 只收 `uid`，由裁判调 `state.airdrop_drop()` 掷方向/距离/损失；`air_adjust` 只收 `hex`，处理滑翔机落点修正。命令只允许空降方席提交，阶段和 `dz_active` 都在裁判校验。
- **视图**：盟军席收到 `markers/points/spent/done/gliderPending`；德军席只收到 `mode/noPoints/dzActive/dzSide` 和公开落点结果，滑翔机 `options` 在对手视图里被擦除。`ViewMirror` 新增 `_apply_air`，并给空降/增援首次入场的算子补 `unit_state` 动态壳，否则客机只收到 hex、盘面没有这枚算子。
- **客户端入口**：INS 联机时，点历史落点不再本地 `airdrop_drop`，改发 `air_drop`；滑翔机修正点高亮格改发 `air_adjust`。裁判回执按 `seq|kind|uid` 去重，只弹一次空降判定卡，并自动选同排下一枚。
- **断线恢复**：`MatchSession._capture_state()` 补 `dz.side/mode/selected/setupHold/altMarker/altOptions/choice` 与 `airState.noPoints/points/spent/done/gliderPending`。此前只存 `active/markers/airdrop`，重连后已投送名册会丢，能重复投同一枚。
- **测试**：新增 `tests/test_net_ins_airdrop.gd`，42 条断言 0 失败。覆盖 FJ/INS 能力表、当时大厅拒绝 FJ 房、5.4 历史 DZ、德军越席被拒、盟军投送推进序号、双方视图、重复命令、断线恢复已投送名册、客机镜像 DZ/落图。联机、空投、FJ 兼容与 UI 共 18 个测试复跑 0 失败。
- **未做（当时）**：FJ 的 `queue_order`/`resolve_orders`/`confirm_choice` 联机命令；INS 5.9+ 的 DZ 选择、落点放置与滑翔机逐枚修正；5.4 只是空投片通过，整局 8 步验收仍未跑。FJ 三剧本的裁判会话和 5.1 直连已在后续补上。

## 2026-12-15 INS 5.4 裁判会话整局

在历史空投片的基础上，把 5.4 从开局推到 12 回合终局，验证空投、滑翔机修正、增援、超堆叠、爆桥和存档恢复能否在同一局里连续走完。

- **测试**：新增 `tests/test_net_accept_ins_5_4.gd`。盟军席逐枚 `air_drop`，有滑翔机待选时用 `air_adjust` 选第一个落点；其余阶段由当前行动席 `end_phase`，通用待选按类型作答。中途和终局各做一次 `MatchSession.resume`，比对状态摘要。
- **结果**：135 条断言 0 失败；177 个阶段、37 次投送、18 次滑翔机修正、60 次待选、292 个序号；到第 12 回合终局，VP 可算、无残留待选，中途与终局恢复摘要一致。
- **修出的真实缺陷：爆桥待选没有席位**。INS 3.2 的桥只记桥面，不记决定方；`Flow._bridge_decision()` 直接读 `b["side"]`，导致联机待选 `owner=""`。`MatchSession.submit()` 用空席位答复时返回 `NOT_JOINED`，整局卡在第一次爆桥。现改为：桥数据有 `side` 就用它，没有则回退 `state.profile.bridge_blast_side()`（INS 为德军）。修复后同一测试从 22/8 失败变为 135/0；`tests/test_ins_bridges.gd` 复跑 0 失败。
- **客户端 UI 回归**：新增 `tests/test_net_ins_airdrop_ui.gd`，16 条断言 0 失败。覆盖盟军空降窗、德军不露盟军名册、点落点发 `air_drop`、滑翔机点高亮格发 `air_adjust`、爆桥待选只给德军（爆破/保留），盟军只看到等待。测试暴露 `_net_after_refresh()` 只保留 FJ 空运窗，把 INS 历史空投窗一并隐藏；现改为 FJ 与 INS 的联机空运窗都保留并按席位/pending 重开。
- **未做**：真实双客户端 UI 点击、大厅建房、断线重连和终局界面记录仍按 8 步验收口径待跑；本次只证明裁判会话、存档恢复与单进程 UI 接线。

## 2026-12-15 P0-10 裁判孤儿回收

大厅被强杀时不会执行 `OS.kill(matchPid)`，旧裁判会一直占着监听端口和存档锁；大厅重启后再拉新裁判，就会撞上旧锁。现在由裁判自己盯大厅进程。

- **大厅拉起裁判**：`server/lobby_main.gd` 在 `match_config.json` 里写 `lobbyPid = OS.get_process_id()`；大厅重启后 `_restart_match()` 会把旧配置里的 `lobbyPid` 换成当前大厅 pid，避免新裁判一启动就误判“大厅已退出”。
- **裁判自检**：`server/match_main.gd` 每秒检查一次 `OS.is_process_running(lobby_pid)`；发现大厅不在了就跳出主循环，走正常收尾，`host.stop()` 释放端口、`store.release_lock()` 删除存档锁、`LeaseScript.clear()` 清掉租约，然后 `quit(0)`。直连裁判不写 `lobbyPid`，不受影响。
- **验收**：新增 `tests/test_net_match_orphan.gd`，12 断言 0 失败。测试真实拉起 `server/match_main.gd`，配置假大厅 pid，确认裁判进入监听后自行退出、租约文件已删除且不再有效、端口可重新 `listen`、存档锁已删除且可重新 `acquire_lock`。另增 `tests/test_net_lobby_restart_orphan.gd`，10 断言 0 失败：旧租约未失效时房间保持 playing 且不重拉；清租约后新大厅下一次巡检立即重拉，房间仍保持 playing。
- **回归**：`test_net_launcher` 13/0、`test_net_lobby_service` 128/0、`test_net_lobby_restart_active` 22/0、`test_net_lobby_fj_5_1` 39/0 均 0 失败。

## 2026-12-15 FJ 5.2/5.3 专属空运 UI

FJ 三剧本共用一套空运窗，但 5.2 的条件空运单位和 5.3 的体育场/村庄特殊伞降不能只靠 5.1 的首单 Ju-52 测试代表。

- **5.3 特殊伞降**：新增 `tests/test_net_fj_special_ui.gd`，从真实 `main.tscn` 载入 5.3，切到轴心空降阶段；在名册与地图中逐格找 `placement(..., "paradrop")` 返回 `special=stadium/village` 的落点，设置 `drop_selected` 与入场方式后点落点，断言发出 `air_plan`，且 `hex`/`choice` 正确。盟军席位复查空运窗不显示。
- **5.2 条件空运**：同一测试载入 5.2，标记条件空运已解锁，确认条件单位进入名册并带 `air_landing` 选项；点机场 49.16 发 `air_plan`，断言机场与入场方式随包送出，盟军看不到轴心空运窗。
- **结果**：20 断言 0 失败。该测试只验证 UI 入口与载荷，条件解锁/机场控制的完整规则仍由作品规则测试与裁判会话测试覆盖。
- **水上飞机**：同一测试在 5.3 名册中找到带 `seaplane` 方式的单位与合法部分水域落点，点落点发 `air_plan`，断言落点与 `choice=seaplane`。
- **仍未覆盖**：终局界面记录。

## 2026-12-15 联机终局界面记录

`tests/test_net_game_over_ui.gd` 不再手工伪造 `game_over`：先用 `MatchSession` 把 FJ 5.1/5.2/5.3 与 INS 5.4 真推到终局，再把终局 `GameState` 交给真实 `main.tscn`，检查结算窗标题、正文、按钮和“回主菜单”动作，并切换两个席位确认正文逐字一致。32 断言 0 失败。

| 作品 | 剧本 | 双方共同终局结论 |
|---|---|---|
| FJ | 5.1 | VP 0 → 荷军胜利 |
| FJ | 5.2 | 德控机场 0/3，威廉明娜女王被俘，荷兰政府被俘 → 德军胜利 |
| FJ | 5.3 | VP 15（交通线 2 格 +0，4 回合 D 区增援 +2，5 回合 D 区增援 +2，6 回合 C 区增援 +3，6 回合 D 区增援 +1，10 回合 B 区增援 +1，威廉明娜女王 +3，荷兰政府 +2，荷兰黄金储备 +1） → 德军小胜 |
| INS | 5.4 | VP 0（XXX Corps 补给未通到阿纳姆城区） |

- 两个席位看到的 `dialog_title` 都是“★ 游戏结束”，`dialog_body` 都等于 `state.vp_summary()`，按钮都只有“回主菜单”，`_dialog_exits=true`。
- 这是无人工操作、按空降与结束阶段推进的基线局，用于终局界面一致性记录，不作为平衡性结论。
- 仍未覆盖：FJ 三剧本跨进程首单空运与 INS 5.4 跨进程均已在随后两节补上。

## 2026-12-15 INS 5.4 跨进程真实双客户端

前面的双端测试都在同一个 Godot 进程里驱动两个客户端；这只能证明视图和命令逻辑，不能证明两个真实进程同时入房、各自轮询、收到同一序号广播。本节补上进程级验收。

- **裁判**：父测试写出 `match_config.json`，用 `Launcher.pick_port(8090)` 起真实 `server/match_main.gd`，读取它写出的 `invite.json`，把盟军/德军两席邀请分给两个子进程。
- **客户端**：新增 `tests/net_client_proc.gd`。每个子进程是独立 Godot，读邀请文件，用 `DirectMatchScript.join_text()` 建 `GuestSeat`，实例化真实 `main.tscn`，设置 `work_id=it-never-snows`、`scenario_id=5.4`、`game_mode=NET`，轮询到 `ready` 后写 ready JSON；父测试确认两席都 ready，再同时放行。
- **动作**：盟军子进程从 `airdrop_roster()` 中挑第一枚 `airdrop_can_drop()` 返回合法的单位，提交 `air_drop`；德军子进程不发命令，只等同一 `committed`。两边都把最终 `seq`、`status`、`viewTurn/viewPhase/viewActive` 写盘。
- **测试**：新增 `tests/test_net_ins_5_4_cross_process.gd`，29 断言 0 失败，连续两次复跑一致。断言覆盖：裁判起进程并写出两席邀请、两客户端进程各自 ready、席位/阵营正确、同一 `matchId`、开局 `seq` 一致、盟军命令成功、双方序号都推进到 `开局seq+1`、双方仍 `ready`、回合/阶段/行动方一致、裁判退出。
- **修出的探针问题**：最初探针取 `roster[0]` 的 uid，5.4 开局该单位不是可空投状态，裁判拒绝后序号不推进；改为遍历名册找 `airdrop_can_drop().ok` 的单位。另一个问题是父测试把开局基准当成 0，实际邀请快照的 `seq=1`；现改为从 ready JSON 读基准，期望 `基准+1`，不再硬编码。
- **边界**：本测试载入真实 `main.tscn`，但命令由探针直接调 `GuestSeat.submit()`，不是人工点地图；盘面点击路径由 `test_net_ins_airdrop_ui` 等单进程 UI 测试覆盖。两者合起来才是“进程级同步 + UI 入口”的完整链路，不能把本测试当成人工双开验收。
- **仍未覆盖**：Android 真机与 PC 互通、公网 WSS/443、Linux 长稳；这些仍按 P0-3/P0-4/P0-5/P0-6 待外部条件。

## 2026-12-15 FJ 5.1/5.2/5.3 跨进程首单空运

INS 5.4 的跨进程探针证明的是历史落点 `air_drop`；FJ 走的是完全不同的 `air_plan` / `air_plan_resolve`。本节用同一套进程级方法，把 FJ 三剧本各推到空降阶段并结算一单 Ju-52。

- **推进阶段**：FJ 开局不在空降阶段。两个客户端各自读 `state.active_side`，只有当前行动方发 `end_phase`，提交后等 `turn/phase` 与 `client.view` 对齐；另一方只轮询。这样不会两边同时提交，也不会把阶段推过去。
- **轴心动作**：到空降阶段后，轴心从 `airdrop_roster()`、`airdrop_choices()`、`placement()` 找第一单合法组合，依次提交 `air_plan` 和 `air_plan_resolve`。盟军不提交空运命令，只等轴心把 `done.json` 写好，并轮询到自己的 `seq` 追上轴心。
- **结果**：`tests/test_net_fj_5_1_cross_process.gd`、`test_net_fj_5_2_cross_process.gd`、`test_net_fj_5_3_cross_process.gd` 各 29 断言 0 失败，四件跨进程测试（含 INS 5.4）复跑均 0 失败。

| 剧本 | 种子 | 首单 | 落点 | 安排/结算序号 |
|---|---|---|---|---|
| FJ 5.1 | 5101 | C272 | 1.18 | 3 / 4 |
| FJ 5.2 | 5201 | C273 | 36.04 | 3 / 4 |
| FJ 5.3 | 5301 | C272 | 1.18 | 3 / 4 |

- **探针修正**：盟军原先读到 `done.json` 就收尾，可能还没轮询到 `air_plan_resolve` 的广播，最终 `seq` 会偶发落后。现改为读完 leader 的 `seq` 后继续轮询，直到自己的 `seq` 追上才写最终结果。
- **边界**：每个剧本只安排并结算一单，不等于完整空降波次。FJ 5.2 的条件空运、5.3 的体育场/村庄特殊伞降与水上飞机仍有单进程 UI 接线测试（`test_net_fj_special_ui` 20/0），但未在跨进程测试里逐项点击；防空/飘散/着地损失待选也没有在本节逐项作答。P0-1b 仍不能标记为“全流程通过”。

## 2026-12-15 FJ 5.1/5.2/5.3 跨进程完整空降波次

上一节只结算一单，无法证明 `air_plan_resolve` 之后的多单队列、逐单防空和波次关闭。本节把同一波扩到 6 单：轴心连续安排 6 个合法算子，再一次性 `air_plan_resolve`；随后按 `pending.side` 由轴心/盟军各自处理待选，直到账本 `stage=closed`。

- **首单靠防空网**：探针首单优先找盟军防空单位射程内的合法伞降格，并排除体育场/村庄特殊落点；这样盟军席一定会收到至少一次 `type=aa` 的 `air_choice`，不是只等广播。
- **双方待选分工**：轴心只答 `side=axis` 的飘散/地形损失，盟军只答 `side=allied` 的防空；未轮到自己时只轮询，不抢交。每次作答仍走 `_submit_wait`，以裁判广播后的 `seq` 为准。
- **结果**：`tests/test_net_fj_5_1_cross_process.gd`、`test_net_fj_5_2_cross_process.gd`、`test_net_fj_5_3_cross_process.gd` 各 33 断言 0 失败；连续两次复跑一致。

| 剧本 | 种子 | 整波单数 | 首单/落点 | 轴心待选 | 盟军防空待选 | 结束序号 |
|---|---|---|---|---|---|---|
| FJ 5.1 | 5101 | 6 | C272 @ 1.21 | 0 | 1 | 10 |
| FJ 5.2 | 5201 | 6 | C273 @ 38.11 | 0 | 1 | 10 |
| FJ 5.3 | 5301 | 6 | C272 @ 1.21 | 0 | 1 | 10 |

- **探针修正**：原先 `fj_airflow` 只找第一单；现改为 `_plan_fj_wave()` 连续安排多单，`_drive_fj_choices()` 按 `pending.side` 分流作答，直到 `stage=closed` 才写 `done.json`。盟军仍要等轴心 `done.json` 的 `seq` 追上后才收尾，避免先退进程。
- **边界**：这是同一波 6 单的进程级验收，不是把 24/36/72 点 Ju-52 全部飞完；三剧本的全点数真实双客户端由后文“FJ 5.1/5.2/5.3 全点数跨进程”覆盖。也没有覆盖条件空运、特殊伞降、水上飞机的跨进程人工点击。Android/公网长稳仍按 P0-6 待补。

## 2026-12-16 FJ 5.1/5.2/5.3 全点数跨进程

新增 `test_net_fj_5_1_full_cross_process.gd`、`test_net_fj_5_2_full_cross_process.gd`、`test_net_fj_5_3_full_cross_process.gd`，把三剧本的 Ju-52 点数全部走真实双客户端网络：

- **调用链**：父进程拉起 `server/match_main.gd`，两个独立 Godot 进程各自载入 `main.tscn` 加入同一裁判；探针新增 `--wave-limit` 和 `--use-history`。5.1/5.2 不预排历史，5.3 先 `air_plan_historical` 再补排；旧 6 单用例仍用默认参数。
- **5.1**：轴心连续安排 24 单，盟军席作答 1 次 `type=aa` 防空；本波没有触发轴心飘散/地形损失待选，34 条断言 0 失败，固定种子 `5101`。
- **5.2**：轴心连续安排 36 单，盟军席作答 1 次 `type=aa` 防空；34 条断言 0 失败，固定种子 `5201`。
- **5.3**：历史落点预排 57 单、普通盘面补排 18 单，共 75 单、72 点；盟军席作答至少 1 次 `type=aa` 防空，36 条断言 0 失败，固定种子 `5301`。
- **结果**：三剧本合计 104 条断言 0 失败；每波账本关闭、无残留待选，两席结束序号、回合/阶段/行动方一致。
- **回归**：原三剧本 6 单跨进程仍各 33 断言 0 失败；`wave-limit` 默认 6、`use-history` 默认关闭，没有改变旧行为。
- **边界**：5.3 的跨进程全点数由探针直接发 `air_plan_historical`，不是玩家点按钮；人工按钮链路已由 `test_net_fj_5_3_full_wave_ui` 13/0 覆盖。全点数波次没有自然触发地形损失/着地损失；轴心窗口由 `test_net_fj_airdrop_ui` 23 断言 0 失败的合成待选覆盖。条件空运、特殊伞降、水上飞机的跨进程人工点击仍待，Android/公网长稳仍按 P0-6 待补。

## 2026-12-15 FJ 5.1/5.2/5.3 全点数波次

`tests/test_net_fj_full_wave.gd` 补上“把 Ju-52 点数全部排完”的命令层验收。测试经 `MatchSession` 提交真实裁判命令，不绕过 `NetAirdrop`：

- **排单**：先 `air_plan_historical` 取历史落点，再用合法普通伞降格补排，直到 `airdrop_available_points("airDrop") == 0`；5.1 历史落点已够 24 点，5.2 为 18 历史 + 18 补排 = 36 点，5.3 为 57 历史 + 18 补排 = 72 点。
- **结算**：一次 `air_plan_resolve` 后按 `pending.side` 逐项作答防空/飘散，直到账本 `stage=closed`；三剧本均实际触发 `type=aa` 与 `type=scatter` 待选，防空归盟军、飘散归轴心。
- **结果**：三剧本合计 42 条断言 0 失败；每个剧本最终 `flown` 等于初始点数、无残留待选、历史落点预排非空。
- **边界**：这是单进程 `MatchSession` 的全点数命令结算，不是真实双客户端网络验收；三剧本的全点数真实双客户端由前文“FJ 5.1/5.2/5.3 全点数跨进程”覆盖。5.1/5.2/5.3 的人工盘面点击由下一节覆盖。全点数波次没有专门构造地形损失/着地损失；轴心的着地/地形损失窗口由 `test_net_fj_airdrop_ui` 23 断言 0 失败的合成待选覆盖，不替代真实波次触发。

## 2026-12-16 FJ 5.1/5.2/5.3 全点数 UI 链路

新增 `test_net_fj_5_1_full_wave_ui.gd`、`test_net_fj_5_2_full_wave_ui.gd`、`test_net_fj_5_3_full_wave_ui.gd`，把三剧本的 Ju-52 点数全部走盘面按钮：

- **环境**：每个剧本各起一套真实 `main.tscn` + 真实 `MatchSession`，轴心席 `a` 执 FJ；不启进程、不启大厅，专注 UI 命令链路。
- **5.1**：24 点全部由 `_on_drop_hex()` 排单，`air_plan` 连续 24 次被接受；结算后处理 1 次本方待选，`flown=24`，11 条断言 0 失败，固定种子 `5101`。
- **5.2**：36 点全部由盘面排单，`air_plan` 连续 36 次被接受；结算后处理 12 次待选，`flown=36`，11 条断言 0 失败，固定种子 `5201`。
- **5.3**：先点“历史落点”排 57 单，再用盘面补排 18 单至 72 点；结算后处理 17 次待选，`flown=72`、排单 75（含 0 点算子），13 条断言 0 失败，固定种子 `5301`。
- **结果**：三剧本 UI 合计 35 条断言 0 失败；每波点数排空、账本关闭、无残留待选。
- **边界**：这是单进程盘面命令链路，不是真实双客户端网络验收；盟军防空 UI 由 `test_net_fj_airdrop_ui` 覆盖，三剧本全点数真实双客户端由前文跨进程用例覆盖。

## 2026-12-16 好友直连阵营与监听端口

好友直连页补齐方案 2.1 中“房主选阵营、可改监听端口”的入口：

- **阵营**：新增 `DirectSideOpt`，按作品 `sides` 生成阵营下拉；切换作品时由 `_init_direct_pick()` 重新校验，非法阵营回落到该作品第一方。选择写入 `player_side`，创建时锁进 `a/b` 席位。
- **端口**：新增 `DirectPortEdit`，默认 `7777`，填 `0` 让系统挑空闲端口；创建时校验 `0–65535`，端口占用由 `DirectMatch` 返回错误，玩家改端口后重新创建。
- **邀请**：创建成功后状态显示实际监听端口；邀请仍由 `DirectHost.invite_text()` 生成，客机按邀请里的端口连接。
- **测试**：新增 `test_net_home_direct_fj.gd` 与 `test_net_home_direct_ins.gd`，各 20 条断言 0 失败：FJ 列出 5.1/5.2/5.3、不列 5.4，房主 axis、客机 allied；INS 只列 5.4，房主 allied、客机 german；两边都用 `port=0` 自动挑端口并入席。
- **回归**：`test_net_home_direct.gd`（含新阵营/端口控件）、`test_net_fj_direct.gd`、`test_net_direct_facade.gd` 均 0 失败或 PASS。
- **边界**：仍是本机 `127.0.0.1` 过程内直连；跨公网仍需房主做端口映射，首版不自动改路由器。房主重启后续局仍走既有存档/续局凭证，不在本次新增入口。

## 2026-12-16 INS 5.1–5.12 联机入口与 DZ/LZ 放置

把 INS 从“只放 5.4 历史空投”扩到 12 个剧本，补的是 DZ/LZ 放置命令，不是另造一套空降规则：

- **门禁**：`NetCaps.scenario_gate("it-never-snows", …)` 放行 5.1–5.12；首页、直连、服务器大厅、等待室改剧本和裁判开局共用这一处。直连页的 INS 下拉现在列出 5.1–5.12，不再只列 5.4。
- **命令**：新增 `air_dz_choose`（二选一）、`air_dz_place`（标记 + 格）、`air_dz_historical`（按历史格铺满）和 `air_dz_confirm`。裁判调用 `GameState.dz_choose/dz_place/dz_place_historical/dz_confirm`，客户端只发意图；客机视图经 `NetViewMirror` 回填 `markers`、`dzAltMarker`、`dzAltOptions`、`dzMode`。
- **5.1**：自由放置 12 个标记；可以逐格点，也可以按历史格铺满后确认，确认后进入德军初设。
- **5.2/5.3**：历史方案保留波兰旅 `A45.05 or A39.11` 两格高亮，玩家点选后自动确认；5.3 沿用 5.2 的批次表。
- **5.9/5.10/5.11**：未选方案前既不能直接放置，也不能用“历史铺满”绕过二选一；选自由后回到 2.1b 放置，选历史后按历史格收口并免空投点。
- **5.5–5.8**：没有 `airdrop.json` 条目，不弹放置窗，按各自初设/增援直接开局。
- **席位隔离**：敌方席的 `air` 视图不带 `markers`、`dzAltMarker`、`dzAltOptions`；DZ 命令的 `last` 会去掉 `marker/hex/placed/choice` 和 `result.hex`。房主即使坐德军席、手里是完整裁判局面，盘面也按 `_side_can_see(dz_side)` 过滤标记和高亮；敌方格点击不再被“先选一个 DZ/LZ”的提示吞掉。
- **测试**：`tests/test_net_ins_dz_place.gd` 覆盖 12 剧本门禁/载入/开局、5.1 逐格与铺满确认（确认后进入德军初设）、5.2 二选一、5.9 未选方案防绕过与自由方案、5.10 历史方案收口，0 失败；`tests/test_net_ins_dz_ui.gd` 9 断言 0 失败，验证盟军点格发 `air_dz_place`、确认发 `air_dz_confirm`、放完自动选下一枚、德军窗不可见且点格不被吞；`tests/test_net_ins_dz_cross_process.gd` 真实裁判进程 + 两个独立客户端进程，5.2 盟军提交 `air_dz_place`，29 断言 0 失败。
- **回归**：`test_net_ins_airdrop.gd` 42/0、`test_net_ins_airdrop_ui.gd` 16/0、`test_net_lobby_ins_5_4.gd` 38/0、`test_net_accept_ins_5_4.gd` 134/0、`test_net_home_direct_ins.gd` 21/0 均通过；`test_ins_airdrop.gd` 本地 UI 也全过。
- **边界**：本次验证的是“入口 + 放置命令 + 席位隔离”，不等于 12 个剧本的 8 步整剧验收全部跑完。5.5–5.8 的整局、5.3/5.12 的长回合与增援、各剧本终局/断线重连仍按待办清单逐条验收；Android 真机与公网 WSS 仍按 P0-3/P0-6 待外部条件。

## 2026-12-16 PVP 待选不预选、不代答

- `NET` 开局在 `app.gd` 的联机分支直接 `ai = null`，不会走 `_maybe_auto_setup_ai()`、`_maybe_auto_*`、`_ai_turn()`；PVE 的 AI 自动路径只由 `_is_pve()` 进入。
- 联机待选按裁判下发的 `decision.mine/owner` 只给对应席位；对手只看到“等待对手选择…”，不生成可提交按钮。`_net_answer()` 只在玩家点选后发答复，不存在按超时或唯一选项自动提交。
- 撤退逐格：每个单位从“选择落点…”开始，不预选第一格；全部单位选完前“确认撤退落点”禁用。与 PVE 的 `_open_retreat()` 口径一致。
- 炮击减损：不预选第一枚单位；未选前“确认减损”禁用。与 PVE 的 `_open_step_loss_choice()` 口径一致。
- 推进：不自动勾选唯一候选，玩家要自己点单位或明确选“不推进”。
- **测试**：`tests/test_net_ui_clicks.gd` 增加“撤退不预选、未选禁用、选完可确认”“炮击减损不预选、选中后可确认”，全套 0 失败。
- **边界**：联机显示层仍用 `_net_decision_panel` 承接裁判下发的 `decision`，不是把 PVE 的 `choice_card` 原样搬过来；两者共用同一组规则状态与选项语义。这样不会让客户端本地改状态，也不需要为两边各写一套规则 UI。

## 2026-12-16 INS 剩余小剧本会话整局

- 新增 `test_net_accept_ins_5_5.gd`、`5_6`、`5_7`、`5_9`、`5_10`、`5_11`、`5_12`；每局都从 load_work 经 `MatchSession.setup_new` 开裁判，按 owner 席位处理增援/超堆叠/爆桥待选，中途与终局各恢复一次并比对 state 摘要。
- 结果：5.5 `23/0`（144 阶段、6 待选、150 序号）；5.6 `26/0`（90 阶段、9 待选、99 序号）；5.7 `25/0`（134 阶段、8 待选、142 序号）；5.9 `80/0`（260 阶段、56 待选、319 序号）；5.10 `71/0`（261 阶段、49 待选、311 序号）；5.11 `47/0`（256 阶段、25 待选、282 序号）；5.12 `27/0`（91 阶段、9 待选、100 序号）。
- 5.9 额外验证 2.1b 二选一：未选方案时 `air_dz_historical` 被拒；盟军席显式选 `free` 后才可铺历史格并 `air_dz_confirm`。5.10/5.11 显式选 `historical` 后裁判直接收口并免空投点。
- **仍未跑**：INS 5.1（自由放置 12 标记 + 空投名册）、5.2/5.3（波兰旅二选一 + 空投批次）、5.8（0 初始单位，需确认场外/增援造局）。这些要连双端 UI 与断线重连一起验收，不能只凭会话层通过就标“整剧完成”。

## 2026-12-16 FJ 全专规联机补齐

按 FJ 专规把联机缺口从“空运分单/防空/飘散”补到其余规则链路，新增 `tests/test_net_fj_rules.gd`（真实 `MatchSession` + 双席 `view_for` + `NetViewMirror`）119 条断言 0 失败：

- **PRE_BARRAGE 空中弹幕**：空中支援改由 FJ 规划器（`airSupport`）处理，`air_plan`/`air_plan_cancel` 支持带空格飞机编号（如 `Ju-87b 1`）；轴心席安排并结算，盟军席以 `air_choice` 作答高射炮，轴心代答被 `WRONG_SEAT` 拒绝；双方视图标明 `planner=airSupport`，盟军看不到轴心订单与仅属轴心的待选；结算后账本关闭且可正常结束阶段。
- **5.3 特殊伞降与水上飞机**：体育场、村庄特殊伞降排与水上飞机走同一套 `air_plan`，裁判按 FJ 规则记 `special` 标记；特殊伞降直接落预定格并带 `stadium_jumper`，不触发防空/飘散；水上飞机落部分海格；盟军客机镜像能看到落点。
- **5.2 条件空运**：按规则要求机场德控、无敌防空覆盖且原有空降部队全部到位后由裁判解锁；未解锁时 `air_plan` 被拒；解锁后轴心客机账本同步 `conditionalUnlocked`，名册出现条件单位并可选择 `air_landing`，裁判接受订单，盟军客机看不到轴心订单。
- **专规动作（`rule_action`）**：黄金、战俘护卫（同格另一守备接管）、重组、卡车上/下车、持续炮击布设/撤掉、撤离均由裁判执行；修复裁判只传裸字段导致重组/卡车因与菜单动作字典不等被判非法的问题（改为从 `unit_rule_actions` 合法动作表重建）；对手越席被拒；双端视图和 `work.vpLedger` 同步 `goldCarrier`、`pow`、`truckLoads`、`unloadedPassengers`、`reorganized`、`fjFire`、`fjEngineer` 与 `engineer_works`，算子 `controller/face_back/exited/stadium_jumper` 等字段同步到客机。
- **2.9 运河架桥（`engineer`）**：裁判按 `engineer_candidates` 重新校验候选格边后开工，非法格边拒绝；作业先写 `vp_ledger.fjEngineer.pending`，下一回合移动阶段完工写入 `engineer_works`，客机经 `work` 块同步后 `engineer_work_for` 可查询；对手越席被拒。
- **协议与镜像**：`protocol.gd` 新增 `rule_action` / `engineer` 白名单与载荷校验；`view_mirror.gd` 合并 FJ 账本、恢复工兵作业与扩展单位字段，并按 `planner` 把空降/空中弹幕账本分别写入 `airlift` / `fjAirSupport`。
- **测试结果**：`test_net_fj_rules` 119/0；回归 `test_net_fj_special_ui`、`test_net_fj_airdrop`、`test_net_fj_airdrop_ui`、`test_net_fj_full_wave`（42/0）、`test_net_accept_fj_5_1/5_2/5_3`（31/0、65/0、109/0）、`test_fj_printed_rules`、`test_net_fj_direct`、`test_net_home_direct_fj`、`test_net_ui_clicks`、`test_home_menu` 全部 0 失败。
- **边界**：本次验证覆盖裁判会话、协议、双端视图镜像与 UI 接线；真实两进程的逐项人工点击（条件空运/特殊伞降/水上飞机/专规右键菜单）仍可作为发布前跨进程专项补测。INS 的对应分支不受影响（`airdrop_net.gd` INS 分支未改）。

## 2026-12-16 FJ 专规真实两进程逐项人工点击

新增 `tests/test_net_fj_ui_rules_cross_process.gd`，并在 `tests/net_client_proc.gd` 增加 `fj_ui_special` / `fj_ui_conditional` / `fj_ui_menu` 动作；父进程拉起真实 `server/match_main.gd`，两个独立 Godot 进程各自载入真实 `main.tscn`，全程通过真实 app 的窗口按钮、盘面点击与 `PopupMenu.id_pressed` 提交命令，并在两进程核对同一 `seq`、落点与镜像状态：

- **5.3 特殊伞降与水上飞机（新局，无预置存档）**：两席各点结束阶段按钮推进到 AIR_DROP；轴心在空降窗选体育场排/村庄排/水上飞机并点盘面落点，再点“结算空降”；盟军与轴心各自按 pending 作答直至波次关闭。核对三类目标各一、均落在点击格、体育场排 `stadium_jumper=true`、双端落点与标记镜像一致。
- **5.2 条件空运（预置满足解锁条件的检查点）**：预置原有空降部队全部到位、机场 49.16 德控且无敌防空覆盖，真实裁判从检查点恢复后账本 `conditionalUnlocked=true`、名册含条件单位；轴心在真实空降窗选 C249 与机场 49.16 并结算，双端 C249 落点一致。
- **专规右键菜单/按钮**：5.3 黄金装载（盟军同格 C106，经 `PopupMenu.id_pressed` 触发，双端 `goldCarrier=C106` 且 `moves_gold` 为真）；5.3 重组（C024 重整 C106，动作带 `uid/item` 经裁判合法动作表重建，双端 C106 满步）；5.2 撤离按钮（C029 选中后点撤离按钮，双端 `hex=""`、`exited=true`）；5.3 运河架桥（C261 选“运河架桥”进入工兵态，再点盘面候选格边 `2.32`，双端 `fjEngineer.pending.C261` 记录起讫 2.31→2.32，完工仍留待下一回合）。
- **测试基础设施**：`net_client_proc.gd` 改为先等 `guest.status=ready`（拿到本席阵营）再实例化 app，与真实大厅“等待室就绪后才进盘面”的顺序一致；否则 `app.local_side` 会因提前实例化为空，联机结束阶段按钮被误禁用。
- **结果**：`test_net_fj_ui_rules_cross_process.gd` 84 断言 0 失败；回归 `test_net_fj_5_3_full_cross_process.gd` 36/0、`test_net_fj_5_2_full_cross_process.gd` 34/0、`test_net_ins_dz_cross_process.gd` 29/0 全部通过。
- **边界**：条件空运与专规菜单使用父进程预写的 `MatchSession` 检查点，让真实裁判恢复合成前置局面后再由真实 UI 点击；5.3 特殊伞降/水上飞机走完整新局推进。本次未改动生产规则代码，只补跨进程测试探针、测试用例与文档。

## 2026-12-16 罗斯托夫 1.6b 炮击宣布/结算反应窗

按 1.6b 原文“德军可在苏军/德军 Barrage、Movement、Exploitation 阶段任意时点插入空袭，包括苏军炮兵已宣布 Barrage 但尚未执行时”，把联机罗斯托夫的炮击拆为宣布/结算两段：

- **服务端/协议**：`protocol.gd` 新增 `barrage_begin`（载荷 `target/units`）与 `barrage_resolve`（空载荷）白名单及校验；`match_session.gd` 新增 `pending_barrage` 与 `_do_barrage_begin`/`_do_barrage_resolve`。`barrage_begin` 走 `declare_barrage` + 同批空袭 `declare_air_strike`，只登记名单不掷骰；`barrage_resolve` 才逐门 `resolve_barrage`/`resolve_air_strike`（含离图炮兵 `offmap_fire`）并清空待结算。待结算期间原行动方只能结算，`end_phase`、重复宣布、移动等全部被拒；德军可不经空军栏直接 `air_strike` 被拒，必须先 `air_interrupt_begin` 进入插入态；插入期间苏军 `barrage_resolve` 也被锁。`snapshot()`/`_restore()` 与 `view_for()` 增加 `pendingBarrage`（两席公开摘要，不含投骰结果/待选），旧版存档缺键时默认为空。
- **客户端/UI 隔离**：`app.gd` 的罗斯托夫联机炮击窗改为“确认炮击”发 `barrage_begin`；待结算时行动方面板呈锁定态（名单不可增减、按钮变“结算炮击 →”、结束阶段禁用），对手席位不弹苏军炮击面板，只显示待结算横幅并把空军栏提示改为“可插入空袭 N 次（对方已宣布炮击 X，尚未结算）”。德军插入期间苏军面板变“等待对手空袭结束”且按钮禁用；插入结束后恢复可结算。修复 `_air_goes_with_barrage`/`_air_side`：只有行动方自己的空袭并入炮击窗，德军这类插入方在苏军炮击阶段不会因苏军仍有空袭余额而失去空军栏入口。修复客机点空军栏时 `_start_air_mode` 误把异步返回的裁判视图当同步结果、导致直接退出空袭态的问题（新增 `_net_interrupt_requested` 跟踪待确认插入请求，退出时补发 `air_interrupt_end`）。`action_panel.gd` 新增 `barrage_pending`/`barrage_pending_locked` 待结算展示。
- **兼容**：旧原子 `barrage` 命令与各非罗斯托夫作品（AFB/INS/FJ）的联机炮击流程保持不变。
- **测试**：新增 `tests/test_net_rostov_barrage_window.gd` 40 断言 0 失败（协议校验、只宣布不掷骰、两席视图、待结算锁、直接空袭被拒、德军可把苏军炮兵格列为空袭目标、插入态空袭与退出、快照恢复、结算清空、旧 `barrage` 兼容）；新增 `tests/test_net_rostov_barrage_window_ui.gd` 45 断言 0 失败（真实直连房主/客机两个 Main 盘面：真实点炮兵行与“确认炮击”→ 待结算态与结束按钮禁用 → 德军看横幅且空军栏可点 → 点空军栏进入插入态 → 苏军面板锁“等待对手空袭结束” → 德军结束插入 → 苏军点“结算炮击”清空并双端同步）。回归：`test_net_air_interrupt`、`test_net_ui_air_interrupt`、`test_net_ui_clicks`、`test_net_accept_rostov`（56/0）、`test_net_board`、`test_net_air_strike`、`test_net_ins_airdrop_ui`、`test_net_fj_airdrop_ui`、`test_ui_barrage_air` 全部 0 失败。

## 2026-12-16 INS 12 剧本联机全量收口

INS `it-never-snows` 12 个剧本完成三块验收：会话整局、真实大厅双端 UI + DZ 放置 + 断线热重连、全剧本终局自动结算窗。

- **剩余小剧本整局**：新增 `tests/test_net_accept_ins_remaining.gd`，5.1/5.2/5.3/5.8 四剧从 `load_work` + `MatchSession.setup_new` 跑到 `game_over`，处理增援/超堆叠/爆桥待选，中途与终局写检查点并 `SessionScript.resume()` 比对 state 摘要，合计 **429 断言 0 失败**。5.1 自由放置（`air_dz_historical` 铺满再 `air_dz_confirm`；逐枚手放受 2.1b 相邻限制）；5.2/5.3 波兰旅历史二选一；5.8 依靠初设/增援与场外盒跑完 8 回合（实测 30 个单位在状态内，初设盟军），确认可按普通联机剧本处理。
- **全剧本真实大厅双端 UI + 裁判重启热重连**：新增 `tests/test_net_lobby_ins_all.gd`（支持命令行传剧本号分组并行）。每剧真实大厅建房/入席/准备/开局（房主盟军、客机德军），盟军经真实 DZ 放置窗操作：5.1 历史铺满+确认；5.2/5.3 波兰旅两格点选；5.9/5.10/5.11 先选历史方案，5.9 再点波兰旅高亮格；其余无 DZ。双方真实盘面初设确认后比对双端序号/回合/阶段/行动方/公开视图摘要；杀 `DirectHost` 检查两端进入重连态，同存档 `resume_host` + `svg.attach_restarted` 恢复，验证自动回原席、原序号、公开视图与 DZ 落格/待选不丢，随后点真实“结束阶段”按钮或核验待选归属方可见。12 剧断言数：5.1 52、5.2 51、5.3 51、5.4 44、5.5 44、5.6 44、5.7 44、5.8 42、5.9 54、5.10 52、5.11 52、5.12 44，合计 **574 断言 0 失败**。
- **全剧本终局自动弹窗**：新增 `tests/test_net_ins_all_terminal_ui.gd`（支持传剧本号）。每剧经 `MatchSession` 真跑到 `game_over`，把两席 `view_for(seat)` 通过真实 `NetViewMirror` + `app._net_reset_view_cache()` + `app._net_poll()` 下发到两个独立 `main.tscn`，不手工调用 `_show_game_over()`；验证自动弹窗、标题“★ 游戏结束”、正文与裁判 `vp_summary()` 一致、仅留“回主菜单”、`_dialog_exits=true`、盘面镜像 `game_over=true`。每剧 16 断言，12 剧合计 **192 断言 0 失败**。
- **本轮修复的真实缺陷**：
  1. `scripts/net/protocol.gd`：`HEX_CHARS` 增补 `_`，放行 5.1 分幅格号 `E_Top.59.30`，`test_net_ins_dz_place.gd` 增加 101-DIV 带下划线历史格手放断言。
  2. `scripts/app.gd` `_net_after_refresh()`：联机私有窗统一隐藏循环会连盟军 `dz_window` 一起隐藏，真实大厅中 DZ/LZ 放置窗永不显示。现按 `state.dz_active and _side_can_see(state.dz_side)` 保留本席放置窗并 `_refresh_dz_window()`，德军席仍不可见。
  3. `scripts/app.gd` 联机终局：联机走 `_net_submit`，没有本地 `_on_action("end")` 的收尾分支，到终局不会自动弹结算窗。新增 `_net_game_over_shown`（重连在 `_net_reset_view_cache()` 复位），`_net_poll()` 收到 `state.game_over` 时弹出一次 `_show_game_over()` 并隐藏待选板。
  4. `scripts/net/view_mirror.gd` + `scripts/net/match_session.gd`：镜像 `air.noPoints -> state.air_no_points`，修复历史方案客机仍按有空投点显示；`_view_work()` 为 INS 下发 `vpLedger/eliminated/exitLog/reinforcementLog`，镜像端恢复 `eliminated/exitLog/reinforcementLog`（保留原 `vpLedger` 合并），修复 5.11 等客机终局 `compute_vp()` 与裁判结论不一致（原先报“编成池没有匹配单位”、forfeit +0 vs -4）。
- **回归**：`test_net_ins_dz_place`、`test_net_ins_dz_ui`、`test_net_ins_airdrop_ui`、`test_net_lobby_ins_5_4`（38/0）、`test_net_ins_dz_cross_process`（29/0）、`test_net_ins_5_4_cross_process`（29/0）均 0 失败。跨进程测试不要并行同时启动。
- **边界**：AFB/FJ 的 UI 后续由用户自行修改，本轮未提交其它窗口的 FJ 防空/工作区改动；INS 规则若继续修改，需重跑对应剧本整局与大厅/终局验收。

## 2026-12-16 用户新 UI/规则更新接入各作联机

按用户近期提交的 INS/FJ/AFB 新 UI 与规则交互，逐项检查联机下是否可用、是否被 `_net_after_refresh` 隐藏、是否绕过裁判本地改状态，并补齐协议、裁判、镜像与测试：

- **AFB 1.11 补充兵**：
  - 新增 `repl_draw` / `repl_place` / `repl_return` / `repl_flip` / `repl_undo_flip` 命令（协议白名单与载荷校验）；`MatchSession._do_replacement` 只在增援阶段补充兵窗口、由当前行动方本席提交，全部在裁判状态上执行并校验 `ok/reason`；刚落下的算子不能走“补满撤销”。
  - 视图 `work.replacement` 只给当前行动方席位，含 `left/carry/dead/reduced/hexes/drawn/placed/undoable/needChoice`；对手仅收 `active=false`，看不到死杯与待放栏。客机 `apply_replacement_view` 不自行算死杯，UI 直接复用原补充兵窗控件提交命令。
  - `GameState._capture_state/_restore_state` 增加 `work_state`，AFB `capture_work_state/restore_work_state` 保存 `_repl_*` 临时状态；裁判回滚、存档恢复、断线重连不丢待放栏/已放清单/额度。
  - `_net_after_refresh` 保留 `repl_window`；客户端与裁判 `_do_end_phase` 都拦截未处理补充兵（1.11）与未决定的空袭拆分（1.9b），避免 PVP 跳过强制选择。
- **AFB 1.9b 空袭拆分 / 1.10 守备队**：`_net_after_refresh` 保留用户打开的 `air_pick_window` 拆分窗，零拆分/拆分数走 `air_split` 裁判命令；AFB `buildGarrison` 右键动作改走联机 `rule_action` 并在协议 `RULE_ACTION_OPS` 增加白名单；裁判按 `unit_rule_actions` 重建合法动作，对手越席/未知动作被拒。
- **FJ 1.8 防空窗联机多选**：`app._aa_toggle_gun` 在联机下与本地一致，先勾选多门炮卡并高亮盘面，`air_aa_fire` 显示并整批提交 `air_choice {choice:"", choices:[uid...]}`；`air_choice` 载荷允许 `choices` 数组，服务端仅在 `aaGuns` 阶段调用规划器 `commit_aa_guns(hex, choices)`；放弃本格/放弃防空仍走空 `choice`。跨进程测试探针 `net_client_proc.gd` 同步改为真实点击炮卡+开火。
- **INS DZ/LZ 回手/改选**：`NetAirdrop.supports()` 补 `air_dz_unplace`；`_view_ins` 下发 `dzSelected`，`ViewMirror` 镜像到客机 `state.dz_selected`（对手视图清空）；修复回手/历史改选后客机仍选中旧标记、下一次落格放错标记的问题。
- **共用待选板**：联机战斗损失/撤退折损/炮击减损面板补“撤回上一次点选”（仅撤销本席尚未确认的分配，不撤销裁判已结算结果）；炮击减损补“撤回刚才的指派”。
- **测试**：
  - 新增 `tests/test_net_afb_repl_ui.gd` **72 断言 0 失败**（联机 UI 补充兵窗/拆分窗不被隐藏、五个命令载荷与不改本机状态；裁判命令、本席视图/对手隐藏、结束阶段门禁、视图回栏/重放、撤销补满、存档恢复与客机镜像、AFB 守备队 `rule_action` 与越席拒绝）。
  - 更新并回归 `tests/test_net_accept_afb.gd` **17/0**（自动流程补做玩家空袭拆分与补充兵命令后仍跑完整局并恢复摘要一致）；`test_afb_reinforcement_hold`、`test_afb_work` 全 0 失败。
  - 更新并回归 `tests/test_net_fj_airdrop_ui.gd`（防空窗多选炮卡只选中不提交、开火整批 `choices`）、`tests/test_net_fj_airdrop.gd`（含服务端 `choices` 分支与越席/非选炮阶段拒绝）、`tests/test_net_fj_5_1_full_wave_ui.gd` 11/0、`test_net_accept_fj_5_1.gd` 31/0，均 0 失败；`test_net_fj_5_1_full_cross_process.gd` 34/0。
  - 更新并回归 `tests/test_net_ins_dz_place.gd`（含回手视图 `dzSelected` 与客机镜像）0 失败；`tests/test_net_ui_clicks.gd` 0 失败。
- **边界**：本轮未覆盖/未改动其它窗口正在进行的 AI 难度入口等未提交工作树文件；AFB/FJ 后续若继续改 UI，需要按同一套“窗口保留 + 裁判命令 + 本席视图 + 快照恢复”同步检查。

## 2026-12-17 用户新 UI 更新后联机适配与部署准备

针对用户最新提交的 UI（INS 弹药分段/简报、主菜单操作说明、胜利条件详情窗、顶栏时间/天气与弹药、AI 难度入口）逐项核对联机路径：

- **问题定位**：新胜利条件详情窗在客机读本地 `state.compute_vp()`，但客机镜像此前缺：
  - Rostov：`entered`、`eliminated`、profile `_coheld`（曾同时控制多格地点），导致进入分、曾控制进入分、德军损失分显示与裁判不同；且 `reconstructions/_coheld` 未进存档。
  - FJ：`eliminated`、`exit_log`，导致伞兵损失分与俘虏撤离判定在客机算错。
  - 客机 `ViewMirror.apply()` 未推进 `state_revision`，INS `compute_vp()` 的 `_vp_cache` 在同回合内可能不失效。
  - `ContentManifest._scan_dir()` 会把 `data/works/fj/*.bak_*` 本机备份文件算入摘要；服务器用干净的 `git archive` 包时摘要不同，会造成 FJ `PACK_MISMATCH`。
- **修复**：
  - `scripts/net/match_session.gd`：Rostov `_view_work()` 返回 `entered/eliminated/workState`；FJ 返回 `eliminated/exitLog`（保留 `vpLedger/engineerWorks`）。
  - `scripts/net/view_mirror.gd`：镜像 `entered` 与 `workState`（调用 profile `restore_work_state`）及 FJ 损失/撤出日志；每次 apply 递增 `state_revision`。
  - `scripts/works/rostov/profile.gd`：新增 `capture_work_state/restore_work_state` 保存 `reconstructions` 与 `_coheld`。
  - `scripts/net/content_manifest.gd`：扫描目录跳过名称含 `.bak` 的备份副本。
- **验证**：
  - 新增 `tests/test_net_ui_updates.gd` **51 断言 0 失败**：
    - Rostov 2.1 进入分、多格全控后失守仍给进入分、德军装甲损失扣分均与裁判同分；联机客机打开胜利条件详情窗显示“当前局面/VP 地点”；操作说明窗可开且不产生任何命令/答复。
    - FJ 5.1 终局伞兵损失与 `exit_log` 镜像后 `compute_vp()` 的 `vp/allied` 与裁判一致；联机客机第 5 回合顶栏显示“夜间”。
    - INS 5.4 联机客机第 6 回合显示“上午”，弹药 chip 显示德军池 17、裁判改为 9 后镜像刷新为 9。
    - FJ 内容清单无 `.bak` 条目且仍含本作剧本。
  - 回归：`test_net_manifest` 9/0、`test_net_accept_rostov` 56/0、`test_net_accept_fj_5_1/5_2/5_3` 31/67/109 全 0、`test_net_accept_afb` 17/0、`test_manual_victory`、`test_time_chip` 全部通过。
- **范围说明**：AI 难度入口只在 PVE 房间与盘面出现，联机不实例化 AI，无需联机协议/镜像改动；`scripts/ui/*` 与 `data/manual/*` 不进内容摘要，但 `scripts/core/victory_details.gd`、`scripts/core/operation_manual.gd` 按现行口径属于 core 摘要，新增后所有作品旧在途局会报 `PACK_MISMATCH`，需双方同版或按旧构建恢复。
- **SSH 部署准备**：新增 `deploy/` 自动化与模板（Linux 安装、Caddy/certbot 续期、systemd、防火墙、备份、自检、Windows 打包脚本），与 `docs/SCS联机-M4上线手册.md` 第 8 节路径/字段一致；Linux shell 脚本已通过 `bash -n` 语法校验，模板 JSON 可解析。尚未连接真实服务器执行公网部署，公网 TLS/Caddy、Linux RSS/容量需 SSH 到位后实测。

## 2026-12-17 INS 1.15 工兵渡口/架桥/爆桥联机适配

对用户最新提交的 INS 工兵规则修正（跨整格渡口、工兵取消/替换自己的渡口、桥接单位架桥与爆桥状态、浮筒就位与 5.4/5.7 初设指定渡口）补齐联机层，规则本身不改：

- **候选生成共用核心**：`GameState` 新增 `engineer_self_full_pairs(hx)` 与 `engineer_candidates(uid, kind)`，原 `app.gd` 的单边/跨整格渡口、闭合水格/全格桥/炸毁桥格中锚、撤渡口候选完整迁入核心；`app._engineer_candidates` 先问作品层（FJ 运河桥）再回落核心，单机与裁判共用同一份判定。
- **联机裁判**：`protocol.ENGINEER_KINDS` 增加 `ferry/setup_ferry/ferry_down/bridge`；`MatchSession._do_engineer` 按 `setup_ferry`（仅初设方/初设阶段）与其余工兵动作（当前行动方/移动阶段）分别校验，经候选校验后调用 `profile.engineer_apply` 或 `state.take_down_ferry`，全部在裁判状态上执行；`_do_setup_confirm` 补 5.4/5.7 初设渡口门槛“先指定初设渡口”，`_handle_command` 对 `engineer/setup_ferry` 放行同 `setup_place/setup_confirm` 的初设席位门禁。
- **视图与镜像**：`view_for` 增加 `lastEngineer`（本席工兵结果，供提示/架桥掷骰卡）；INS `_view_work` 下发 `engineerWorks/bridges/pontoonReady/ferryCrossings/bridgeQueue`；`ViewMirror` 恢复 `bridges/pontoonReady/ferryCrossings/bridgeQueue` 并清 `_supply_cache`，客机移动成本、补给迹线、工兵候选与桥/渡口标记和裁判一致。
- **界面**：联机 `_engineer_click` 所有工兵作业统一提交 `engineer` 命令，客机不本地改局面；`_net_consume_engineer` 消费裁判结果（架桥弹同单机掷骰结算卡，渡口/撤渡口/初设指定渡口弹对应 toast，仅本席显示）；`_net_after_refresh` 不再隐藏本方初设的“指定渡口”按钮，并按初设方/可见性/未指定状态启用。
- **联机测试**：新增 `tests/test_net_ins_engineers.gd`（5.4 初设渡口门槛与拒绝越席/镜像、5.7 跨整格渡口创建/撤渡口/架桥与动态视图字段镜像，0 失败）；新增 `tests/test_net_ins_engineer_ui.gd`（真实盘面 FakeGuest 下初设指定渡口按钮、移动阶段渡口点击提交而不本地改状态，0 失败）。修正 `tests/test_net_ins_airdrop.gd` 历史 DZ 归属方断言（用户 116c9dd 已让固定历史 DZ 保留 `dz_side=allied` 以便盘面显示）。
- **回归**：`test_ui_smoke`、`test_ins_setup`、`test_ins57_ferry_ui`、`test_ui_engineer_ammo`、`test_ins_engineers`、`test_ins_bridges`、`test_ins_ferry_follows_engineer`、`test_net_ins_engineers`、`test_net_ins_engineer_ui`、`test_net_ins_5_4_cross_process`、`test_net_accept_ins_5_4`（134/0）、`test_net_accept_ins_5_7`（25/0）、`test_net_ins_dz_ui`、`test_net_ins_dz_place`、`test_net_ins_airdrop`、`test_net_ins_airdrop_ui`、`test_net_ui_clicks`、`test_net_ui_updates`、`test_net_board_setup`、`test_net_board_move`、`test_net_move_ui`、`test_net_fj_rules`、`test_net_fj_ui_rules_cross_process` 均 0 失败；全剧本终局 UI `test_net_ins_all_terminal_ui`（12 剧四组并行）四组各 48/0，合计 **192 断言 0 失败**。