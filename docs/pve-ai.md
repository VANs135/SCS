# PVE 应答 AI

老兵、王牌可在开局前点难度栏的「模型关」开启[模型指挥](llm-goal-command.md#十四p8-自主对手)。启用后对手每次普通移动最多使用一次模型额度，决定战役重点。顶栏显示「选案中」「模型」或「本地」，悬停可查看调用状态。预设关闭，史实与新兵始终走本地指挥。

玩家自己的指挥入口见[对局内作战参谋](staff-dock.md)。四作共用行军规划、逐条校验和玩家批准流程。参谋单独读取当前席位的作战目标，AI 对手不接收玩家命令。

一句话：AI 只做**玩家在界面上做的那些决定**（选目标、走格、开火、进攻、结束阶段），掷骰、补给、DG、VP 全部还是规则层的事。所以 AI 不可能越权，它调的就是 `GameState` 的公开接口。

## 1. 手动 / 自动分工

| 操作 | 谁做 | 入口 |
| --- | --- | --- |
| 选单位、点目标格 | 手动 | `_on_hex_clicked()` / `_select_hex()` |
| 逐格移动（含整堆） | 手动 | `move_unit()` / `move_stack()` |
| 选炮兵、按「炮击 →」 | 手动 | `barrage_units_for_target()` / `resolve_barrage()` |
| 发起战斗（点红框） | 手动 | `attackers_for()` / `resolve_combat()` |
| 突击 | 手动 | `overrun_targets_for()` / `resolve_overrun()` |
| 空袭目标 | 手动 | `air_targets()` / `resolve_air_strike()` |
| 结束阶段、推进回合 | 手动 | `end_phase()` |
| 视图开关（控制区/VP/补给）、缩放平移 | 仅玩家 | `_toggle_overlay()`、`board` 手势 |

自动、任何人都改不了：

- 骰子与 CRT 查表、战果、Kill Roll、减损
- 补给追踪、断补标记、断补半值与失 ZOC
- ZOC 加价、地形 MP、过河限制、天气修正
- DG/OOS 效果、超堆叠 DG、撤退损失与推进
- 清理阶段、VP 计分、回合切换与结束判定

## 2. AI 每阶段怎么打

| 阶段 | 行为 |
| --- | --- |
| 增援 / 补给 / 清理 | 没有可点的东西，直接结束 |
| 德军炮击 / 炮击 | 先花掉剩余空袭架次（打守方 D 最高的格），再按守方 D 值从高到低开炮；每一步重算合法炮列表，所以每炮每回合一次、每目标上限、观察员门禁都按规则走 |
| 移动 / 进击 | 单位按「离最近敌军」从近到远排队，逐格靠近，走到邻格就停，把开火权留给战斗阶段；被 DG/OOS/ZOC 挡住时由 `reachable()` 自己拒绝 |
| 战斗 | 只打 odds ≥ 1:1（把地形左移算进去），每次打完重新评估 |
| 突击 | 只在 odds ≥ 4:1 且规则允许时用，宁可不打 |

节奏由 `ai_delay`（默认 0.08 s/拍）控制，一次只做一个决定，做完刷新盘面，所以玩家能看着德军一格一格推。

## 3. 界面怎么配合

- 选边在开局前完成，和斯摩棱斯克同一口径：主菜单「单人游戏 → PVE」先进「选择阵营」，点苏军或德军，AI 自动执另一方；之后才选作品与剧本。选的只是「玩家执谁」，不是「AI 开关」，所以 AI 一定要有对手方。
- PVE 难度在开局前选：选边页是完整「新兵 / 老兵 / 王牌」块，剧本直开行与房间 AI 补位是同一块压成一行；默认老兵。盘面内只显示只读的 `AI 档位` 状态，不提供切换，避免中途改变对手强度。
- 玩家执德军时，AI 执苏军并在开局先走半个回合——`_ready` 里发现行动方就是 AI 方，直接开跑。
- 轮到 AI 时右下角按钮变「AI 行动中」并禁用，玩家点不动阶段。
- AI 半回合结束只在顶部出一行自动消失的提示（`德军 · 炮击 3 · 战斗 7 · 移动 36`），不弹窗、不挡盘面（`_toast()`，2.6 s 自隐）。
- 阶段隔离在 PVE 下按**玩家阵营**算：AI 走棋时玩家点自己的部队仍能看卡，但看不到对方单位明细。

## 4. 边界

- 只有 PVE 需要选边；SOLO 一人控两方、PVP 两人各一方，都不走这一步。
- OCS 是公开信息，没有战争迷雾，所以不存在「隐藏 AI 手牌」这类东西。
- 新兵档（`SimpleAI` 基线）不看补给线，不会为了不断补而后撤，也不会守 VP 城；目前只做「压上去、能打就打」。老兵/王牌档见第 5 节。
- 多人联机只做了大厅与房间（见 `docs/lobby.md`），网络传输未接入；PVE 的对手方可以来自房间的「AI 补位」。
- 回归测试：`tests/test_ai.gd`（AI 半回合必须打完、回合 +1、只动自己的部队、提示非空且不是弹窗、玩家回合不动）。

## 5. 三档决策质量（P2–P4，2026-12-19）

- **调度**：`AiCommander.setup()` 按难度选脑——新兵 `SimpleAI`；老兵/王牌 `TacticalAI`（`scripts/ai/tactical_ai.gd`，继承 `SimpleAI`，共用全部规则入口与动作流程）。同一指挥官换档会换脑。
- **评分器 `AiEvaluator`**（`scripts/ai/ai_evaluator.gd`，只读）：按 `state.state_revision` + 回合缓存；目标价值来自 `profile.ai_brief()` + 在场敌军；补给风险来自 `supply_map()`（空表视为未判定不罚）；威胁图按敌军相邻印刷攻击力；步数价值按攻/防/移动/两步/炮兵。CRT 期望用 `preview_combat()` + 2d6 分布算 `ev/win`。
- **四作简报 `profile.ai_brief(state, side)`**：罗斯托夫取 `victory.locations`（跳过 entryOnly）；AFB 取 `victory.locations` 或胜利表；FJ 取 `bridges[].path` 与 `airfields[].hexes[0]`；INS 取 `victory.objectives` 的 `control_hexes`/`control_ring`（己方要控 1.5、对方 1.0）。基类 `WorkProfile.ai_brief()` 保持返回 `{}`。
- **老兵**：移动在合法候选中按「离最近目标每近 1 格 +8」叠加目标拉力、断补惩罚、ZOC/威胁、堆叠、离图格偏好，原地更优就不动；断补单位可向外挪回补给网；炮击/空袭按守备 + 目标价值 + 堆叠排序；战斗/突袭按 CRT 期望值挑目标（仍守 1:1 / 4:1 门槛）。减损/偏差/空降落点选择也按评估器挑。
- **王牌**：移动候选取老兵分前 8 格，叠加「到该格后下一战斗阶段可打出的最佳相邻攻击收益」与守点预备队加成；单决策预算 140 ms，超时降级回老兵评分并计 `ace_fallbacks`（测试开关 `force_budget_fallback`）。
- 验收：`tests/test_ai_tactical.gd`（四作简报、评估器消费简报、三档调度、王牌降级）；`tests/test_ai_framework.gd`、`test_ai.gd`、`test_ai_step_loss.gd`、`test_ai_campaign_full.gd`、`test_ai_campaign_intent.gd`、`test_ai_reinforcement_move.gd` 等通过。`test_ai_reinforcement_move.gd` 的旧断言以任意孤军格作“前线”参照，新战役计划下 5.12 德军增援实际归向 E_Top.41.20 守备目标，已按新目标更新断言并通过。

## 6. 战役意图与判胜对照（新方案，2026-12-19）

INS 5.12 的使用方法见 [盟军分兵、撤出时限、DeepSeek 参谋室与离线评测](ins-512-ai.md)。下方自对演记录保留当时版本的结果。

### 四作通用的战役安排

三档 AI 通过 `AiCampaignPlanner` 取得各作的胜利路径和守备名单。`ai_operations.gd` 负责在同一局内保持主要方向、为已部署部队分配任务、根据盘面变化重新评估。每作继续决定能走到哪里、谁能撤出、怎样算控制和胜负。新兵按任务调整目标距离，老兵和王牌在目标评分中体现分工。实际移动仍须经过规则判定。以下是四个局部示例。

| 作品 | 战役安排使用的依据 | 仍由作品处理的规则 |
|---|---|---|
| Rostov ’41 | 城市控制与已占目标守备 | 城市所需控制格和胜负条件 |
| Autumn for Barbarossa | 计分地点、分档和争夺顺序 | 分数计算和增援代价 |
| Fallschirmjaeger | 机场、桥梁等目标，空降落地后接续分工 | 空降流程、防空和机场有效控制 |
| It Never Snows | 控制区、道路、桥梁和补给。5.12 的撤出及接替任务优先 | 第 30 军边界、补给追溯、出图和幸存者名单 |

每次最多比较八个候选地点，并在必要时保留上一个方向作为对照。估计当前与下次机动可集中的兵力以及附近敌军压力。单纯切换阶段时，原方向若仍达到最高评分的 85%，可继续执行。敌军接近要地、桥梁变化、断补、部队损失或主计划改变时会重新评估。主力推进期间，可以临时抽调附近部队支援空虚要地。未知的未来骰点、完整敌方反应和未来可通行路线不在这次估计中。

`AiCommander.plan_state().operations` 提供主要方向、逐部队任务、各目标估算和最近 32 次复核的副本。重新开局或重建指挥官时会重新规划。没有增加存档字段、联机指令或模型请求。四作共用本地对手的战役安排；玩家参谋的全阶段建议、阶段/回合托管与编制级 AI 指挥见[对局内作战参谋](staff-dock.md)，托管与编制 AI 复用同一套本地决策核。

可用 `tests/test_ai_operations.gd` 验证四作双方的阶段延续、临时接防、桥梁、损失和补给事件。`tests/test_fj_pve.gd` 还会核对实际空降后的分工。

依据项目根 `SCS-AI-战役意图与判胜对照.md` 增加的一层：

- **战役计划层 `AiCampaignPlanner`**（`scripts/ai/ai_campaign_planner.gd`）：三档 AI 共用；按 `state_revision/回合/阶段/损失数/出图数` 缓存重建。`ai_victory.win_plans` 编译为本方显式胜法（all/count/score、negate_plans、no_losses、historical、latest_turn），无显式胜法时从胜路径合成 `auto_win`/`deny_opponent`，数值判胜再补 tier 0 的 `score_primary` 兜底（避免通用分压过剧本胜法）。记录并对外提供 `primary_plan()/opponent_primary_plan()`、`latest_action_turns()`、`reserved_units()/is_reserved()`、`change_log_entries()`、`best_abandoned_plan()`、`summary()`。不可行计划（缺要求、过最晚时点、无损条件失效、连续断补剩余回合不足、5.12 损失超上限）降级并记录改案理由。

- **判胜对照 `WorkProfile.ai_victory(state, side)`**：四作各自用真实 `compute_vp()` 与剧本胜利数据，返回对该方越大越好的 `score`、从低到高的 `bands[{min,max,text}]`、未/已达成的胜利路径 `paths[{id,label,side,hexes,weight,met,deadline_turn}]` 与 `remaining_turns`（`lastTurn - turn + 1`）。基类返回 `{}`。
  - 罗斯托夫：轴心净分查 `thresholds`，地点目标；苏军取镜像分。
  - AFB：苏军控制分查 22 分平局等档，VP 格为路径；轴心取镜像。
  - FJ：德军−荷军净分查档，桥（`bridges[].path`）与机场为路径；荷军取镜像。
  - INS：盟军 VP 查 `thresholds/levels/winAtVp`，`objectives` 的非 manual 条目为路径（控制格/环给坐标，其余给达成状态与时限），德军取镜像。
- **评估器**：`AiEvaluator` 消费 `ai_victory`，未达成的己方路径格按 `weight × 紧迫度` 并入目标表（剩余 ≤2 回合 ×1.6、≤4 回合 ×1.25，过 deadline 再 ×1.3），对方路径权重 ×0.8 作为守点要点；提供 `band_rank()`、`plan_summary()`。
- **增援部队的合理运用**：
  - 有代价增援（FJ 5.2/5.3、INS 5.11 等 `optional + vpCost`）：`TacticalAI._step_reinforcement()` 先算扣分后档位，**掉档就放弃**并写入日志「放弃增援 …：原因」；不掉档（或无代价）才入场。
  - 入场落点仍按评估器目标拉力/堆叠/道路行军条件挑格，而目标拉力现在包含判胜路径与紧迫度，因此增援优先投向当前胜负所需的方向。
- **行军目标选取（2026-12-19 自对演补修）**：行军不再按几何最近去追散兵。`AiEvaluator.goal_hexes(uid)` 只取未达成的己方胜利路径格（对方路径保留为争夺/固守要点；无战役路径时才回退简报目标），出图格只对 `unit_may_exit(uid)` 为真的单位开放；`goal_priority()` 按「权重 ÷ (1+距离)」挑具体目标，并降低已被友军占住的己控目标权重，使控制环等多格目标自动铺开。`TacticalAI._move_targets()`/`_best_goal()` 改用该目标表；FJ 过桥的 `ai_cross_goal` 仍优先覆盖。
- **FJ 增援与已达标兜底（2026-12-19 修复）**：FJ 没有独立增援阶段，增援窗在移动阶段开头由 `_open_reinforcement()` 打开，过去 `SimpleAI.step()` 只在 `REINFORCEMENT` 阶段处理增援，导致 AI 放完增援时移动阶段已被 `end_phase()` 收尾，援军当回合无法行动。现在 `step()` 只要 `reinforcement_hold_pending` 为真就先落增援，再走移动队列。另修 `AiEvaluator.goal_priority()`：己方胜利路径全部达成（`_goal_w` 为空）时，兜底敌军目标不再被误判为 `-INF`，避免 AI 达标后整军停摆。
- **INS 首回合清断路德军 + 离图炮兵（2026-12-20）**：`SimpleAI._step_barrage()` 接入 `offmap_units_for_target()` / `offmap_fire()`，盘上无炮时也按 2.5 离图炮兵开火；同格多候选减损即时用 `choose_step_loss()` 落掉，并按 1.6e 锁定已声明目标打完本格声明炮兵。`AiEvaluator.blocker_score()` 按「入场区/在场友军邻近 + 压住道路/补给边界 + 未 DG」计算拦路分，供炮击、空袭、战斗、突袭排序共用；DG 单位不再投射 ZOC，故压乱后权重降到 0.2 转火下一拦路格。验收：`tests/test_ai_ins_barrage_blockers.gd`（5.12 第一回合炮击/空袭先压南侧 4 个拦路堆叠并打开 E_Bot.6.14 补给；新兵档也会走离图炮）。
- 自对演验证（老兵档，seed 5121/5101）：FJ 5.1 德军拿下穆尔代克铁路桥+公路桥 2/4 桥（此前 0 桥），荷兰仍以未达 bridgeGoal=4 获胜；INS 5.12 盟军 101 空降师与 Guards 均压到控制环，终局占 5/7 环格，中心 E_Top.41.20 与 E_Top.42.20 仍由德军据守，环未达成故 Guards 未启动北缘出图（51 存活、损失≤3），德军胜。后续可练方向：更早清空环内两格并在 T5–T6 完成 Guards 出图。
- 验收：`tests/test_ai_campaign_intent.gd`（四作判胜数据、路径并入目标、末期紧迫度加权、有代价增援掉档拒绝、FJ 5.3 实机放弃流程）；`tests/test_ai_campaign_full.gd`（4 作 20 剧本 × 双方 × 新兵/老兵/王牌 均有计划摘要并绑定评估器；5.8 Uden 连续断补 3 回合紧急加权；5.10 出图 9→10 步白盒；5.12 损失一支后仍可大胜，损失四支后两档均不可行；FJ 5.2 防空覆盖使机场有效控制失效；AFB 22 平/23 苏胜与掉档增援拒绝；Rostov 2.3 侧翼封退路早盘优先、末回合主攻优先）。规则核对同时修正：5.9 `decisive_bridge` 目标格改 `A.49.6`；FJ 4.0a 机场有效控制排除荷军 AA 射程覆盖；AFB 1.8a 德军进过的苏补给源永久失效、日兹德拉仍可被苏收复得分；Rostov 2.3/2.4 Dead Pile 由 `game_state.gd` 初设计入 `eliminated` 且不重复计。
