# PVE 应答 AI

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
- 验收：`tests/test_ai_tactical.gd`（四作简报、评估器消费简报、三档调度、王牌降级）；`tests/test_ai_framework.gd`、`test_ai.gd`、`test_ai_step_loss.gd`、`test_ins_ai_airdrop.gd`、`test_fj_pve.gd` 通过。`tests/test_ai_reinforcement_move.gd` 仅剩 `all 26 moved toward the front` 一项在本次改动前基线即失败（与 AI 无关）。