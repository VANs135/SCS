# SCS 联机 · M0 动作与应答清单（罗斯托夫 2.2）

2026-12-13　｜　对应《SCS联机方案-P2P直连与服务器大厅》8.2 M0 / 第一批开发任务
范围：作品 `rostov-41`、剧本 `2.2`（Fritz On The Mius，4 回合，苏军先手）。本文只盘点“会改盘面或消耗随机数”的入口，以及必须由玩家作答的待选事项。

## 1. 剧本参数

| 项 | 值 | 来源 |
|---|---|---|
| 回合 | 1–4，`lastTurn=4` | `data/works/rostov/scenario_2_2.json` |
| 先手 | 第 1 回合苏军 | 同上 `initiative` |
| 初始天气 | Clear；第 4 回合掷 4–6 转 Mud | `scenario.weather` + `RostovProfile.weather_roll_for` |
| 增援 | 第 2 回合：德军 B 区（C041–C044、C061），苏军 G 区（C070–072、C109–111、C115–117、C138、C157–158）；第 3 回合：德军 C 区（C045–049），苏军 D 区（C085–087、C118–120、C148、C154） | 同上 `reinforcements` |
| 可移区 | `reinforcement_window()=true`，增援必须由玩家在移动阶段开头摆入场区 | `rostov/profile.gd` |
| 初始空袭 | 双方 0；晴天先手骰差额给德军空袭标记（上限 3） | `scenario.airStrikes` + `rolls_initiative` |
| 胜利 | 德军占 6 个地点各 1 VP，进入罗斯托夫 +1；苏军滞留河西 −1；`≤4` 苏军胜 | `scenario.victory` |
| 堆叠 | 3；只在清理阶段与战斗/突袭瞬间查，超堆叠整堆 DG（ROS 1.2a） | `profile.gd` |

## 2. 改盘入口覆盖表

| 改盘入口 | GameState 入口 | 联机命令/待选 | 状态 | 备注 |
|---|---|---|---|---|
| 初设摆子 | `setup_place_unit` | `setup_place` | 已接入 | 按 `setup_groups` 逐组放；对手看不到本席选中/待放清单 |
| 初设确认 | `setup_confirm_side` | `setup_confirm` | 已接入 | 双方各自确认后才开打 |
| 移动 | `move_unit` | `move` | 已接入 | 裁判自己算 `reachable`，不接受客户端 `dist/field` |
| 结束单次移动 | `finish_move` | `finish_move` | 已接入 | 清移动标记、进入下一单位 |
| 增援取舍/入场 | `resolve_reinforcement` | 答复 `reinforcement`（`enter`/`cw`/`ccw`） | 已接入 | 2.2 无独立增援阶段，在移动阶段开头开窗 |
| 炮击宣告 | `declare_barrage` | `barrage` | 已接入 | ROS 1.6e 同一格多炮必须先宣告、后逐门结算；`units` 里的 `air_strike` 标表示同格加入空袭 |
| 炮击结算 | `resolve_barrage` | 裁判内部 | 已接入 | 产生 `kill`/`step` 两类减损待选，走 `step_loss` 答复；同批空袭也在裁判内逐枚结算 |
| 战斗掷骰 | `roll_combat` | `combat` | 已接入 | 只掷一次；`D1r2` 等战果立即入存档 |
| 战斗减损/撤退/推进 | `apply_combat_side`、`finish_combat_advance` | 答复 `combat_loss`/`retreat_hop`/`retreat_loss`/`advance` | 已接入 | 联机双方都是真人，逐格撤退由该方选；`advance` 只由攻方答 |
| 超堆叠处理 | `resolve_overstack_choice` | 答复 `overstack` | 已接入 | ROS 结果是整堆 DG，不是 4.0a 的消灭 |
| 爆桥 | `resolve_bridge_decision` | 答复 `bridge` | 已接入（通用） | 罗斯托夫 2.2 无爆桥剧本数据，保留给其他作品 |
| 阶段推进/回合切换 | `end_phase` | `end_phase` | 已接入 | 会触发天气、先手、重建、清理 DG |
| 德军空袭 | `declare_air_strike`、`resolve_air_strike`、`air_*` | `air_strike`（`target`、`count`、`breakdown`）、`air_split`（`count`） | 已接入 | 1.9 先点名整批再逐枚结算；已有批次时只传 `target`；1.9b 拆分限本人增援阶段；1.6b 打断方按作品 `air_strike_interrupt_side()` 放行 |
| 空降/DZ | `resolve_air_drop`、`airdrop_*` | 尚无 | 不适用 | 罗斯托夫 2.2 无空降 |
| 离图炮击 | `offmap_artillery` | 尚无 | 不适用 | INS 专有 |
| 单位消灭后的重建骰 | `on_unit_eliminated` → `roll_d6` | 裁判内部 | 已接入 | 消耗主 `rng`；重建立即在回合开始摆回入场区，无玩家选择 |

## 3. 待选事项清单

`decision_flow.board_decision()` 的优先序即下表顺序；战斗内部的顺序是
`def_loss → def_retreat → atk_loss → atk_retreat → advance → done`。

| kind | 归属方 | 触发 | 选项 | 落账 |
|---|---|---|---|---|
| `combat_loss` | 守方/攻方 | `roll_combat` 出 `D#`/`r#`/`A#` | `loss`、`retreat`、`units[{uid,steps,capacity,stepLost}]`、`minUnits`、`maxUnits` | 选单位和 `steps`（撤退改判损失），再 `apply_combat_side` |
| `retreat_hop` | 撤退方 | 上一步未走完 | `step`/`steps`、`origin`、`units[{uid,from,hexes}]` | `resume_retreat`，逐格走 |
| `retreat_loss` | 撤退方 | 撤退进 EZOC 或退路被堵 | `count`、`units[{uid,capacity}]` | `apply_retreat_loss(order)`，拥有者派点 |
| `advance` | 攻方 | 守方退空目标格且可推进 | `units`、`target` | `finish_combat_advance` |
| `overstack` | 堆叠拥有方 | 清理阶段/战斗瞬间 | `hex`、`side`、`excess`、`units` | `resolve_overstack_choice`，ROS 整堆 DG |
| `bridge` | 桥所属方 | 敌军逼近爆桥点 | `id`、`name`、`hex`、`roll` | `resolve_bridge_decision(id, blow)` |
| `reinforcement` | 增援方 | 移动阶段开窗且 `hold_pending` | `choices[]`（`enter`/`cw`/`ccw`） | `resolve_reinforcement` |
| `step_loss` | 开炮方或目标方 | 炮击 `kill`/`step` | `hex`、`label`、`units[{uid,name}]` | `finish_step_loss` |

初设不是待选：它由 `setup_place`/`setup_confirm` 两条命令推进，`setup_active` 期间不开放移动。

## 4. 私有字段与可见性

| 层 | 字段 | 为什么不给对方 |
|---|---|---|
| 会话 | `receipts`、`seq`、`decision.id` | 回执用于去重；序号是提交门禁 |
| 随机 | 五条 RNG 的 `seed`/`state` | 下发会泄露未来骰点 |
| 初设 | `setup_groups`、`setup_selected(_unit/_units)`、`setup_placed_units` | 对手不应看到本席还在选哪一组、摆到哪里 |
| 战斗 | `combat.plan`（`*_loss_units`、`*_steps`、`*_paths`）、`_retreat_resolution.paths` | 防守方未提交前，进攻方不能知道它准备损失谁、往哪退 |
| 增援 | `reinforcement_choices`、`reinforcement_hold_pending` | 未摆下前属于本方计划 |
| 存档 | `snapshot.state` 全量、`log.jsonl` digest | 只给裁判；客户端只收 `view_for(seat)` |

`view_for()` 目前下发：回合/阶段/行动方/天气、全部在场单位的格/方/stepLost/dg/moved/attacked、控制权、本席待选、终局 VP。**不下发**：RNG、回执、`combat.plan`、对手待选 `options`。

## 5. 随机源

| 流 | 用途 | 种子偏移 | 落存档 |
|---|---|---|---|
| `rng` | 战斗掷骰、重建骰、通用 d6 | `game_seed` | `seed/state` 十进制字符串 |
| `air_rng` | 空袭骰 | `+4409` | 同上 |
| `initiative_rng` | 每回合先手骰 | `+4411` | 同上 |
| `weather_rng` | 第 4/8/11 回合天气骰 | `+4413` | 同上 |
| `ammo_rng` | 弹药/补给 2d6 | `+4415` | 同上 |

恢复顺序必须是“先 `seed` 再 `state`”；只恢复 `seed` 会从头重放，掷骰结果会变。

## 6. 存档必须额外覆盖的字段

`GameState._capture_state()` 之外，`MatchSession._capture_state()` 另存：

- `setup`（active/side/groups/selected/selectedUnit/selectedUnits/placed/sideConfirmed）
- 五条 RNG 的 `seed`/`state`
- `seedValue`
- `reinf`（choices/hold）
- `dz`（active/markers/airdrop）

已验证：`store.load_latest()` 能逐条校验 `digest`，尾坏只截尾、中间坏隔离；`resume()` 能回到同一 `seq`、同一 `decisionId`、同一随机数位置。

## 7. M0 结论与缺口

- **已覆盖**：初设、移动、增援、炮击、空袭、战斗、撤退、推进、超堆叠、爆桥、阶段推进。M1 验收样本（种子 23，苏军第 1 回合 `28.11`，攻 `C121/C122/C123` 打守 `C004`，掷出 `D1r2`）已跑通“提交→掷骰→守方断线→原席恢复→选损失→退两格→推进”。
- **仍待补**：初设阶段的两席并发门禁（现在按 `setup_side` 串行）；盘面待选窗的真实点击（初设、炮击、空袭、撤退逐格、撤退折损、推进、超堆叠、爆桥、增援、炮击减损）。
- **暂不适用**：空降/DZ、离图炮击、工兵/渡口等 INS/FJ 专有入口；接入其他作品时按作品模块声明，不往 `MatchSession` 里塞作品判断。
- **测试入口**：`tests/test_net_match_flow.gd`（裁判层）、`tests/test_net_clients.gd`（双客户端层）、`tests/test_net_air_strike.gd`（空袭命令与拆分）、`tests/test_net_full_ops.gd`（四回合真实移动/战斗/终局）、`tests/test_net_setup.gd`（初设落位/确认）、`tests/test_net_board_setup.gd`（app 初设盘面入口）。跑法：
  `Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_net_clients.gd`
