# 待办事项：AFB 地形执行层与罗斯托夫核对

- 日期：2026-12-12
- 范围：核对与定向修复。证据与验收口径保留，修复只落在各作品自己的专规集。
- 结论：AFB 的 TEC 抄录基本正确，问题集中在执行层与测试口径，已确认 3 项 P1；罗斯托夫的地图、TEC、单位、剧本、入场锚点和胜利条件机械比对基本一致。Turn Record Chart 第 7 格印 Mud，2.3 从第 7 回合开局即泥泞；另有文档过期一项。
- 2026-12-12 已修：AFB-T1/T2/T3/T4、ROS-T1 核对/T2/T3/T6，并把 ROS 入场区从 2 格邻域收回 13 个印刷锚点格（ROS-T5）。ROS-T4（P7 地形目检）已于 2026-12-14 由用户签认关闭。

## 0. 本次实际运行的验证

执行目录：`E:\Project_SCS\SCS`

- `tests/test_afb_work.gd`：`AFB WORK PASS`
- `tests/test_rostov_map.gd`：`ALL ROSTOV MAP TESTS PASS`
- `tests/test_rostov_special.gd`：`ALL ROSTOV SPECIAL TESTS PASS`
- `tests/test_scenarios.gd`：`FAILS 0`（2.3 第 7 回合按 Turn Record Chart 为 Mud）
- 全量无 AI 回归（`_工作文件\run_all_no_ai.ps1`）：`TOTAL PASS=3955 FAIL=0 ERR=0`（入场区收回 13 格后复跑）。

---

## 1. AFB 待办

### AFB-T1（已关闭，2026-12-14 复核）德军沼泽的 `All MP` 被当成禁入

现状：`scripts/works/afb/tables.gd` 已把 `all`（`ALL_MP = 999.0`）与 `p`（`1.0e9`）分开，`profile.movement_step_cost()`
按 1.3a 把 `All` 折算成「用尽当前剩余 MA」（道路、格边河流/湖/渡口/桥、工兵作业仍走各自判定），`tec.json` 的 Swamp 为
`mp_soviet=4` / `mp_german=All`，`tests/test_afb_work.gd` 里 `>= 1.0e8` 的错误期望已删。以下保留当时的诊断记录。

**位置**

- `data/works/afb/tec.json`：Swamp 的 `mp_soviet=4`、`mp_german=All`
- `scripts/works/afb/tables.gd:56-58`：`"all"` 与 `"p"` 都返回 `1.0e9`
- `tests/test_afb_work.gd:77`：德军沼泽期望写成 `>= 1.0e8`

**现象**

`All` 和 `P` 在代码里完全同义，`step_cost()` 把 `1.0e9` 当作不可进入。地图 172 个沼泽格中，103 个没有任何道路/车辙/铁路格边，德军现在不能进入、不能攻击、不能投射 ZOC；只有 69 个有路格边的沼泽能靠道路分支进入。

**原文口径**

AFB TEC 图例的 `All` 是“进入即用尽全部移动力”，不是禁止进入。`All` 与 `P` 必须是两种不同状态：`P` 是不可进入，`All` 是进入后剩余 MA 归零。

**期望**

- 德军沼泽格可进入，进入后剩余移动力为 0（或按本作移动步骤折算成“消耗全部 MA”）。
- 不能把 `All` 直接映射成 `1.0e9`。
- 无路沼泽进入后的攻击/ZOC 口径按通规处理，不能因为 `All` 被误判成 `P` 而全部禁掉。
- `test_afb_work.gd:77` 的错误期望必须删除，改成可进入且剩余 MA 为 0 的断言。

**验收**

- 有路沼泽：沿路进入，按道路成本。
- 无路沼泽：德军可进入，进入后 MA 归零。
- 苏军沼泽仍为 4 MP。
- 不再用 `>= 1.0e8` 作为“正确”期望。

---

### AFB-T2（已关闭，2026-12-14 复核）河流格边没有按方区分成本

现状：`scripts/works/afb/profile.gd` 的 `edge_cost()` 已按 `unit_def.side` 取表 —— 苏军 Minor `+1` / Major `+2`，
德军 Minor `+2` / Major `+3`，`tests/test_afb_work.gd` 补了同一条河格的双方断言。以下保留当时的诊断记录。

**位置**

- `scripts/works/afb/profile.gd:144-152`：`edge_cost()` 固定返回 Minor `1.0`、Major `2.0`，完全没有读取 `unit_def.side`

**现象**

德军渡河每次少付 1 MP：Minor River 应为 `+2`，Major River 应为 `+3`；苏军才是 `+1/+2`。地图有 840 条 `minor_river`、130 条 `major_river` 格边记录，德军移动范围被系统性高估。测试里没有按方断言的河流用例。

**原文口径**

AFB 专规 1.3a：德苏两张 TEC 除“较密地形”（Light Woods、Heavy Woods、Swamp）和河流类型的 MP 成本外完全相同。河流成本必须按方取表。

**期望**

- 苏军：Minor `+1`，Major `+2`。
- 德军：Minor `+2`，Major `+3`。
- 桥仍为 `0`；纯湖仍为 `P`。
- `edge_cost()` 必须使用传入的 `unit_def.side`，不能只按格边类型返回固定值。

**验收**

- 同一河流格边，苏德两方各跑一次成本断言。
- 桥、湖、道路组合不被这次修改破坏。

---

### AFB-T3（已关闭，2026-12-14 复核）桥/湖优先级与桥上攻击

现状：`edge_cost()` 已先判 `bridge`（返回 `0.0`）再判 `lake`（`IMPASSABLE`），`can_attack_across_edge()` 对 `bridge` 放行；
`A.18.23 N`、`A.18.24 S` 两条 `bridge+lake+track` 格边有测试兜住。以下保留当时的诊断记录。

**位置**

- `scripts/works/afb/profile.gd:146-149`：先判 `lake`，再判 `bridge`
- `scripts/works/afb/profile.gd:158`：`can_attack_across_edge()` 只判 `lake`

**现象**

地图里正好有两条 `bridge+lake+track` 格边：`A.18.23` 的 `N`、`A.18.24` 的 `S`。当前 `lake` 先返回 `IMPASSABLE`，核心 `step_cost()` 在 `edge >= INF` 处提前退出，后面的道路分支救不回来；桥上攻击也被 `can_attack_across_edge()` 禁掉。

**核心语义**

`scripts/core/game_state.gd` 的 `step_cost()` 允许道路抵消格内禁止地形成本，但不能抵消未处理的禁入格边；因此作品层必须先判 `bridge`，再判 `lake`，否则 `bridge+lake+track` 会被提前判死。

**期望**

- `bridge+lake+track`：按桥处理，可进入、可攻击。
- 纯 `lake`：仍为 `P`。
- `can_attack_across_edge()` 对 `bridge` 放行；纯湖仍禁。
- 若印刷图实际不是桥，应改地图数据，而不是在规则代码里放宽湖。

**验收**

- `A.18.23 N`、`A.18.24 S` 两条边可通行、可攻击。
- 其他纯湖格边仍不可进入。
- 加一条桥/湖组合测试。

---

### AFB-T4（已关闭，2026-12-14 复核）测试补强与错误断言

现状：四条补强都已进 `tests/test_afb_work.gd`（错误 `>= 1.0e8` 期望删除、河流分侧、无路沼泽 `All` 可进入且 MA 归零、
`bridge+lake+track` 通行与攻击），原有正确项保留。以下为当时的清单。

- 删除 `tests/test_afb_work.gd:77` 的 `>= 1.0e8` 错误期望。
- 增加德军/苏军河流成本分侧断言。
- 增加无路沼泽 `All` 的“可进入、进入后 MA 归零”断言。
- 增加 `bridge+lake+track` 的通行与攻击断言。
- 保留现有正确项：Light Woods 苏 2 / 德 3、Heavy Woods 苏 3 / 德 4、Road/Track/Rail 成本、战斗左移、弹幕修正、Overrun、苏军 Swamp 4 MP / Minor +1 / Major +2。

### AFB 已确认正确的部分

- TEC 数值本身抄录正确；德苏差异只在较密地形和河流 MP。
- Light Woods 苏 2 / 德 3、Heavy Woods 苏 3 / 德 4 正确。
- `combat_shift`、`barrage_mod`、`overrun_state` 不按方区分正确。
- 苏军 Swamp 4 MP、Minor River `+1`、Major River `+2` 正确。
- Road `1/4`、Track `1/2`、Railroad `1/2` 正确。
- 69 个有路沼泽德军可沿路进入；问题只在 103 个无路沼泽。

---

## 2. 罗斯托夫核对结果

### 2.1 已核对一致

**地图格**

工作 `data/works/rostov/map.json` 与源 `Rostov_41/图片素材/map/_数据库/map_hexes.json` 按 `col,row` 逐格比对：2044/2044 格，`terrain`、`terrains_present`、`movement_terrain`、`playable`、`on_map`、`state`、`city_level`、`city_name`、`entry_letter`、`supply_source` 全部 0 差异。

- 2044 格，2026 playable，18 deco。
- Open 1752、Hills 163、Swamp 52、Sea 77（2026-12-13 按用户裁定把 `26.09` 改为 Open）。
- `38.04` 为 `["Open","City"]`，守方左移 -1、弹幕 +1；`28.01` 是 deco 格；`38.04 NW` 是 `major_river`；`38.04→39.05` 识别为 Track。

**地图格边**

源 `map_edges_v2.json` 有 3045 条边记录；工作地图的 `hexsides` 与 `edge_traffic` 按方向逐条比对：3045 条全部 0 差异。边型计数：

- `major_river` 147
- `major_river+road+railroad+bridge` 4
- `minor_river` 943
- `minor_river+railroad+bridge` 4
- `minor_river+road+bridge` 16
- `minor_river+road+railroad+bridge` 4
- `minor_river+track+bridge` 40
- `railroad` 231
- `road` 303
- `road+railroad` 48
- `sea_hexside` 550
- `track` 562
- `track+railroad` 52

Rostov 没有 `lake`，也没有 `bridge+sea`；桥+河组合由 `profile.edge_cost` 先判 bridge 处理，和 AFB 的 lake 优先级问题不是同一类。

**TEC**

工作 `data/works/rostov/tec.json` 与源 `ROS_TEC.json` 逐项一致，12 类地形。关键值：

- Open `1` / Mud `1(c)`
- Hills `2` / Mud `2(c)`
- Road `1/4` / Mud `1/2`
- Track `1/2` / Mud `1`
- Railroad `1/2` / Mud `1`
- Village `ot`
- City `1/1`
- Swamp `4 [2](a)` / Mud `4(a)`
- Minor River `+1` / Mud `+2`
- Major River `P [+2]` / Mud `P`
- Sea Hexside `P`
- Entry Area `ot`

`Swamp (a)` 的“摩托化单位仅 Deep Freeze 可进入”、`(c)` 的“摩托化单位泥泞成本翻倍”、Major River `[+2]` 的“仅 Deep Freeze 可过”都已实现。`overrun` 字段也正确：Hills/Village/City/Swamp/河/海为 false，Open 与 Open 上的 Road/Track/Rail 为 true/`ot`。

**单位**

工作 `units.json` 与源 `ROS_Counters.json` 都是 162 枚，ID 集合完全一致。

- `image` 与 `back_image` 逐枚比对：0 差异。
- `attack/defense/movement/steps/motorized/exploit` 对比中只有 22 处 `attack` 差异，全部是炮兵：工作层把炮兵 `attack` 记为 0，另用 `barrage` 字段保存印面弹幕值；源库 `attack` 保存的是弹幕值。对应 `capabilities.barrage.rating/range` 已核对一致，属于字段映射，不是 bug。
- `capabilities` 的 `steps/motorized/exploit/artillery/attack_in_ground_combat/exerts_zoc` 逐枚 0 差异。
- 47 枚两步单位的 `step_stats` 与源 `back.stats`、`back_image` 0 差异。

**剧本**

- 2.1：68（36/32），增援 36 批 94 单位。
- 2.2：68（36/32，继承 2.1），增援 12 批 12 单位。
- 2.3：122（61/61，含 3 个 dead pile），增援 12 批 12 单位。
- 2.4：141（64/77，含 3 个 dead pile），增援 0。

与源 `ROS_Scenarios.json` 逐单位 ID/hex/side/formation 比较：2.1/2.2/2.3/2.4 的 ID 集合完全一致，hex 无差异；只有 2.3/2.4 的 3 个 dead pile 单位工作层 hex 写成空字符串、源库为 `null`，语义相同。2.1 的 94 个增援单位逐 ID 的 `turn/side/areas` 与源库 0 差异；2.2/2.3 的继承筛选与 `docs/scenarios.md` 描述一致。

**入场区**

- `entry_areas.json`：A 1、B 1、C 1（德军）；D 1、E 1、F 3、G 2、H 3（苏军），合计 13 格。
- 地图 `entry_letter` 锚点 13 枚，与源 `entry_hexes.json` 的 13 枚完全一致：A/B/C/D/E 各 1，F 3，G 2，H 3。
- 入场格就是字母锚点本身；不再“锚点外扩 2 格”。通规 5.0c 的沿边缘 10 格 / 内陆 5 格外溢只在全部入场格被封锁时由内核触发，不能预先把邻域并进入场区。

**胜利条件**

- 2.1/2.3/2.4 使用同一组 locations/thresholds；2.2 使用独立 7 个 1VP 目标、`westPenalty="any"`、`lossPenalty=false`。
- 2.1 的 `Enter Rostov at any point 3 VP` 与 `Rostov 15 (5)` 已拆成两条：`entryOnly` 3 VP 与 `Rostov` 的 15/5（5 是“占领过但终局不控制”的 B 值），没有混用。
- 2.2 的目标、阈值（≤4 苏胜 / ≥5 德胜）与源一致。
- 河西罚分、德军装甲/炮兵损失罚分、2.2 的任意苏军罚分都在代码与测试中有覆盖；`vp_loss_adjustment` 用 `steps >= 2` 区分全装甲，炮兵按 `artillery` 计数。

**作品层实现抽查**

`profile.gd` 的 `edge_cost` 先判 `sea`、再判 `bridge`、Major River 仅 Freeze `+2`、Minor River Mud `+2`；`can_attack_across_edge` 对 Major River 要求 bridge/freeze；`attack_across_edge_multiplier` 对 Minor 及过桥 Major 为 0.5；`overrun_allowed_in_weather` 泥泞禁 Overrun；`retreat_steps` 泥泞把 r2+ 收成 r1；`reconstruction_areas` 为德军 A-C、苏军 F-G；`on_cleanup` 清 DG；`rules_overlay` 登记 OOS 的 0.5 攻防移、无炮击/无 Exploit/无 ZOC。未发现与 ROS 1.1–1.8 原文直接冲突的实现点，除下面 2.3 天气。

### 2.2 罗斯托夫待办

#### ROS-T1（P1）2.3 天气：Turn Record Chart 第 7 格为 Mud

**位置**

- `data/works/rostov/scenario_2_3.json`：`weather="mud"`
- 源 `ROS_Scenarios.json` 的 2.3：`weather=null`，正文没有 `Weather: Mud`
- 地图左下 Turn Record Chart：第 1–3 格 Clear，第 4–7 格 Mud，第 8–10 格 Clear，第 11–14 格 Freeze
- `docs/scenarios.md`：误写 2.3 开局“晴”

**复核结果**

ROS 1.8 没有规定“开局一定 Clear”；2.3 从第 7 回合开局，而第 7 格印的是 Mud。工作层原值 `mud` 正确，文档与 `test_rostov_special` 的 `mud` 断言应保留。此前按“源 `weather=null` 即默认晴”的推断已撤销，2.3 不得改成 Clear；首个天气掷骰在 Turn 8。

**验收**

- 2.3 的天气只有一个权威来源：Turn Record Chart 第 7 格。
- `test_rostov_special` 断言 `2.3 starts muddy`。
- `docs/scenarios.md` 的剧本表与数据一致。
- 2.3 的进击/Overrun/空袭/炮击限制按 Mud 生效，Turn 8 起按括号值掷天气。

#### ROS-T2（已关闭，2026-12-14 复核）`docs/scenarios.md` 的“已知缺口”已过期

原文记的三条（2.2 河西 VP 未实现、2.1/2.3/2.4 同类扣分未实现、天气固定晴）现在都不成立：
`docs/scenarios.md:67-71` 已改成“已实现”口径，并补了 2.3 第 7 回合为 Mud、第 4/8/11 回合按印刷回合记录条掷天气、
入场区收成 13 格这几条现状描述。无残留待改。

#### ROS-T3（已关闭，2026-12-14 复核）`docs/rostov-turn.md` 的德军炮击上限写成了无条件规则

`docs/rostov-turn.md:26` 现为「上限：晴无上限；泥泞双方各自掷骰 ÷2 向上取整；严寒仅德军掷骰 ÷2 向上取整」，
与 `profile.artillery_cap()`（Clear 返回 999）一致；同表第 28 行苏军一行也按天气分开写。无残留待改。

#### ROS-T6（已关闭，2026-12-14 复核）2.1 的 `rulesText` 少了源第 6 条说明

`data/works/rostov/scenario_2_1.json` 的 `rulesText` 现在是 6 条，末条即
`For Rostov, Bataysk and Novocherkassk, the second, higher point value is awarded if the Germans control the feature at the game’s end.`
原文抄录已补齐，计分代码本来就按 A/B 值实现。

#### ROS-T4（已关闭，2026-12-14 用户签认）地形库 P7 目检

用户宣布 P7 地形目检完结，`pending_visual` 全部转为 `measured`。落点：源 `map_hexes.json` 的 `meta.status`/`meta.terrain_status` 与 2025 格 `terrain_status`（19 格 `manual` 保留）、运行时 `map.json` 的 `meta.terrain_status`/`meta.terrain_db.source_status` 与同名逐格字段、`work.json` 的 `terrainDBStatus`。`terrain_prev_by_measure.terrain_status` 保留 `pending_visual` 作历史快照，不改。`work.json` 的 `status` 由 `trial` 改为 `map-ready-rules-complete`，与 INS 一致。改前备份在 `_工作文件\rostov_map*.bak_p7.json`。

（原记录）机械比对只能证明“工作副本与源库一致”，不能证明“源库与印刷图一致”，故签认前不作为最终验收。

#### ROS-T5（已修，2026-12-12）入场区曾外扩 2 格

源 `entry_hexes.json` 只有 13 枚锚点；旧 `entry_areas.json` 曾按“锚点外扩 2 格、同字母并集”扩成 A/B/C 各 12 格、F 35 格、H 36 格。这违反通规 5.0“放进指定入场区域内的六角格”：非入场格也会开入场窗，并错误获得入场格的炮击/空袭豁免；5.0c 的 10 格/5 格外溢也失去“全部入场格被封锁”的前置。现已改为字母锚点本身：A/B/C/D/E 各 1，F 3，G 2，H 3，合计 13 格；生成器 `tools/build_scenarios.py` 同步改口径。

#### ROS-T6（P3，见上：已关闭）2.1 的 `rulesText` 少了源第 6 条说明

原记：源 2.1 的 `rules_text` 有 6 条，工作 `scenario_2_1.json` 的 `rulesText` 抄了 5 条。现已是 6 条（见 2.2 段 ROS-T6 条），无残留。

#### ROS-T7（已关闭，2026-12-14）单位 `type`/`name` 未与源库逐项对照

新增只读脚本 `tools/check_ros_units.py`：按 `counter_id` 把运行时 162 枚对回源库 `ROS-SC-2.4` 的 setup `full`
（141 枚）与 `counters_final.json`（21 枚），检查 id 集合、`name`、`type`/`class`。结果：

```
源库计数器 162 枚 / 剧本点名 141 枚 / 运行时 162 枚
name 不一致 0、type 不一致 0、运行时多出 0、剧本缺 0、计数器表缺 0
ROSTOV UNITS OK
```

口径提醒：运行时 `name` 取的是剧本条目的 `full`（印面全称，如 `2-2-10 Arm Cav Bn (LAH)`），
计数器表的 `name_raw` 只是团/营简称（如 `LAH/LAH`），直接拿 `name_raw` 比会得 141 条假差异。

### 2.3 未覆盖/待确认

- ~~未跑完整 `test_turn_flow`、`test_ui_smoke`~~ 已补跑并通过（全量非 AI 回归 `FJ/ROS/INS` 各段 `FAIL=0`）。
- ~~单位 `type`/`name` 未逐项与源库对照~~ 见 ROS-T7，已关闭。
- 地图 P7 目检已于 2026-12-14 由用户签认（见 ROS-T4）；2.3 的初始天气已按 Turn Record Chart 第 7 格定为 Mud；入场区已按 13 个印刷锚点格收敛。

---

## 3. 建议的修复顺序

1. AFB-T1：先把 `All` 与 `P` 分开，修德军无路沼泽不可进入。
2. AFB-T2：河流成本按 `unit_def.side` 取表。
3. AFB-T3：桥优先于湖，桥上攻击放行。
4. AFB-T4：改错误测试，补分侧河流、无路沼泽、桥/湖用例。
5. ROS-T1：按 Turn Record Chart 第 7 格确认 2.3 为 Mud，不为“默认晴”改数据。
6. ROS-T2/ROS-T3：更新两份过期文档。
7. 跑 `test_afb_work`、`test_rostov_map`、`test_rostov_special`，再补 `test_turn_flow`、`test_ui_smoke`。
8. 最后做 P7 地形与入场区目检（2026-12-14 已签认，`status` 改 `map-ready-rules-complete`）。

## 4. 2026-12-12 修复记录

- **AFB-T1**：`AfbTables` 把 TEC 的 `All` 与 `P` 分开；`All` 用可进入哨兵值，`movement_step_cost()` 在德军无路沼泽按“当前剩余 MA”折算；苏军仍是 4 MP，有路沼泽仍走道路成本。
- **AFB-T2**：`AfbProfile.edge_cost()` 读取 `unit_def.side`：德军 Minor `+2` / Major `+3`，苏军 Minor `+1` / Major `+2`。
- **AFB-T3**：`edge_cost()` 与 `can_attack_across_edge()` 先判 `bridge` 再判 `lake`；`A.18.23 N` / `A.18.24 S` 的 `bridge+lake+track` 可通行、可攻击，纯湖仍是 `P`。
- **AFB-T4**：删除沼泽 `>= 1.0e8` 的错误期望；补分侧河流、真实无路沼泽“进入后 MA 归零”、有路沼泽沿路成本、真实 `bridge+lake+track` 通行/攻击断言。
- **ROS-T1**：核对 Turn Record Chart 后确认 2.3 第 7 回合开局即 Mud；`scenario_2_3.json` 保留 `mud`，测试保留 `mud` 断言，文档改为“第 7 格 Mud”。
- **ROS-T2**：`docs/scenarios.md` 的天气“已知缺口”改为“已接”，写明 2.1/2.2 开局晴、2.3 第 7 回合开局为 Mud、第 4/8/11 回合按括号值掷天气。
- **ROS-T3**：`docs/rostov-turn.md` 德军炮击上限限定为“泥泞双方掷骰、严寒仅德军掷骰、晴无上限”；苏军行同步修正。
- **ROS-T6**：`scenario_2_1.json` 的 `victory.rulesText` 补入源第 6 条；测试断言为 6 条。
- **ROS-26.09（2026-12-13，用户裁定）**：`26.09` 主地形保持 `Open`，北侧 N/NE/NW 三面可通行，南侧 SE/S/SW 三面按 `sea_hexside` 封锁；`data/works/rostov/map.json` 已按源库重导（3054 条边），`test_rostov_map` 增加该格地形与格边断言。全库计数变为 Open 1752 / Sea 77。

已跑定向回归：`test_afb_work`、`test_rostov_map`、`test_rostov_special`、`test_work_modules` 全 PASS。全量非 AI 测试日志合计 `3963 PASS / 0 FAIL / 0 ERR`（全量脚本在 UI 段被工具超时打断，剩余测试已补跑）。P7 状态已于 2026-12-14 统一为 `measured`。

## 5. 提交边界

- 不把 `README.md`、`data/works/AFB-专规集.md` 等用户侧文件混入提交。
- 临时脚本和工作产物只放 `_工作文件`，不提交。
- AFB/FJ 交接文档与 FJ 未跟踪文件继续单独处理，不与罗斯托夫修复混在一起。
