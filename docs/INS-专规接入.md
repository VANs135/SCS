# It Never Snows 专规接入说明

2026-12-04 · 工程 `E:\Project_SCS\SCS` · 规则版本 INS v1.1

## 这次接了什么

专规规则层 + 单位/剧本/表格数据层 + 地图。当前 5.4 等剧本可开局；训练/教学模式仍按既有入口单独处理。

| 内容 | 位置 | 状态 |
|---|---|---|
| 专规正文 1.0–4.0 | `data/works/ins/rules.json` | 已入库 |
| 规则附录 APP3–APP6、APP8–APP11 | 同上 | 已入库 |
| 勘误 16 条 | 同上 `errata` | 已入库 |
| 作品元数据 | `data/works/ins/work.json` | 已更新 |
| 结构化专规开关 | `data/works/ins/profile.json` | 已入库 |
| 单位库 686 | `data/works/ins/units.json` | 已导入 |
| 剧本 5.1–5.12 | `data/works/ins/scenario_5_*.json` | 已导入 |
| TEC 13 类地形 | `data/works/ins/tec.json` | 已导入 |
| CRT 11×7 | `data/works/ins/crt.json` | 已导入 |
| APP1/APP2 到场表 | `data/works/ins/ooa.json` | 已导入 |
| 专规查询 | `scripts/works/ins/rules.gd` | 已实现 |
| TEC/CRT 查询 | `scripts/works/ins/tables.gd` | 已实现 |
| 作品 Profile | `scripts/works/ins/profile.gd` | 已实现 |
| 作品注册 | `scripts/core/work_registry.gd` | 已实现 |
| 作品层 Profile 契约 | `scripts/works/work_profile.gd` | 已实现（不是通规基类） |
| 回归测试 | `tests/test_ins_rules.gd`、`tests/test_ins_data.gd`、`tests/test_ins_fixes.gd`、`tests/test_ins_polish_history.gd` | 通过 |

已接入 `airdrop.json`：5.1 按原文只有 2.1b 的自由放置（12 个标记，首回合可投波兰旅），没有“自由/历史二选一”；历史空投是 5.2 的整场历史方案，5.1 不另造历史分支。5.2 的波兰旅按历史表分批：第 4 回合仅 `AT Pol AT Co`（INS-0670）到 A49.18，第 8 回合 10 个主力连（INS-0671–INS-0680）到 A45.05/A39.11；首回合名册不含波兰旅。**原文写 `A45.05 or A39.11` 的波兰旅 DZ 不自动选主格**：5.2/5.3/5.9 历史方案开局把两格压金色，玩家点其中一格后才落标记并自动确认，T8 主力随所选格落点；5.4 固定 A45.05，不弹二选一。5.3/5.4/5.12 为历史固定格并按增援表批次抵达；5.9/5.10/5.11 为自由/历史二选一，历史方案第 4 回合起只保留弹药空投点。`within` 半径初设仍由玩家在初设窗口落点，不再把它当作未入库的 DZ/LZ 缺口。地图 `map.json` 已接入，11,006 格与桥型明细可用；Entry Area A–L 已入 `entry_areas.json`。剧本条目另有 `excludeUnits`：`match` 为空的师属标记会按同师兜底，剧本点名不用的算子（5.12 的 501 团全团、502 团 1 营）必须在这里挡掉，否则会混进空降名册。反向同理：5.10 的 `C48.07`、5.11 的 `E36.17`/`C31.09` 是 XXX Corps 的地面进场入口，印表把它和空降行印在同一张表里；`_build_air_schedule()` 只收 `airborne_mode` 为 `parachute`/`airlanding` 的算子，近卫装甲师、43 师这些地面部队由 `table_reinforcement_batches()` 按普通增援在入口格落地，不进空投批次与名册。2.1h 的 `Pilot` 算子同样不进名册（自由方案与历史方案同一口径）：1ABN 第一次动用滑翔点时由 `InsProfile.on_glider_landed()` 免费到场，不掷骰、不花点；到场后挂成待放清单（`air_pilot_pending`，允许格为 1ABN 滑翔 DZ/LZ 及其六邻格），由玩家在盘面上逐枚点格放置（`airdrop_pilot_place()`），空投面板显示「Pilot 待放 N 枚」；阶段结束时 `airdrop_pilot_auto()` 兜底摆放，六格都放不下才按无处可放消灭，不卡阶段。

## 已结构化的专规

- **1.1 回合顺序**：盟军有 Air Drop；双方有 Road March、Barrage、Movement、Combat、Exploitation、Supply、DG Removal。阶段序已映射到核心 `Phase`（`airDrop`/`roadMarch`/`dgRemoval` 都有枚举）；空降、道路行军和入场区流程均已接地图与单位数据。
- **1.3b 铁路**：铁路不算道路。
- **1.5 堆叠**：默认 4；Full Hex Bridge 1；Entry Area A 豁免；已架桥的舟桥单位不计堆叠；移动/进击阶段结束超堆叠消灭，撤退后超堆叠 DG；超堆叠不得突袭。
- **1.6a 突袭资格**：仅黄色 Exploit 单位可突袭。
- **1.6b MA Na**：不能道路行军/移动，被迫撤退消灭，无 ZOC。
- **1.6c 工兵**：德军 Pioneer 视为 Engineer。
- **1.7 DG**：攻/防/移动/炮击减半，无 Exploit、无 ZOC、不能道路行军、不能执行工兵职能。
- **1.8a 补给**　德军向西、北、东的 Entry Area 追溯。XXX Corps 须在 5 格内接通道路，不得使用轻桥、渡口或预制桥。盟军空降师先向本师 Glider & Div Troops DZ/LZ 追溯（团级 DZ 不算；被德军控制时不可用）。盟军移动阶段开始时，若有补给的 XXX Corps 单位（含 2.3 尚未解放的配属装甲；已解放的配属装甲归空降师，不再算 XXX Corps 单位）与该师任一单位相距不超过 3 格，该师自此改用 XXX Corps 补给。会师记录随撤回、读档和联机视图同步。
- **1.8b 炮兵弹药**　德军共用一个弹药池，盟军三个空降师各用一个。黄色炮兵每次炮击消耗 1 点，能用 XXX Corps 补给的炮兵弹药无限。5.1 和 5.3 每个空降落地的黄色炮兵带来 4 点弹药，即使炮兵在落点被消灭，弹药仍然到账。
  - 德军按 1.1 和 1.8b 在己方**增援阶段**掷 APP3，第 1 回合照常掷骰。初始库存与回合补点分别计算。5.5 和 5.6 按剧本固定加点，5.7 和 5.8 弹药无限，5.9 至 5.12 将查表点数除以 3 后向下取整。盟军空投弹药在空降阶段入账。
- **1.9 间接射击**：炮兵无 ZOC、不能参加地面攻击；射程按格数；无 LOS。
- **1.10 炮击**：每炮每回合一次；同一目标必须先声明全部炮击单位再结算；DG 后逐次 Kill Roll；黄标 4–6、75/88 5–6 且射击方选目标、其他 6。
- **1.11 空袭**：盟军 2d6 上限 10、德军 1d6 上限 5；盟军只能瓦耳河以南、德军只能以北；空袭视为 Barrage Rating 4/2，不需观察员、不耗弹药。5.5–5.12 的 `airStrikeRule` 会改骰数（一/两骰）、除数（2/3）或只允许单方掷骰。
- **1.12 道路行军**：需在道路格、非 DG/OOS、不叠堆（入场区仅限入场当回合例外）、距敌至少 3 格；不能进入敌邻格、不能跨预制桥、不能测试桥梁；空降当回合最多 12 格。
- **1.13–1.16 桥/渡口/工兵**：Full Hex Bridge 堆叠 1；Enclosed hex 仅 DUKW 可过且不得停在里面，落入该格的空投单位/弹药点消灭；13 条渡口为两格中心连线，每条渡口每回合 4 个单位（双向合计）、仅移动阶段、过河后本阶段不能再动；工兵需在移动阶段开始时相邻且非 DG；舟桥 4–6 成功；轻桥禁止装甲（含装甲椭圆，见下）。
- **1.16 装甲椭圆的口径来源**：原文只写「unit symbol 里有 armor oval 的单位不能过轻桥」，也就是**印面符号**，不是数值字段。
  2026-12-14 用户按印面逐枚复核源库，共标出 **79 枚** `armor_oval: true`（其余 607 枚缺省 = 方框）：armor 31、infantry 25（半履带营：1/2 Welsh、Grenadier / Coldstream / Irish Guards、A/Nott、A/44 等）、
  recce 19、artillery 4（自行炮）。因此 `class=armor` 不能一刀切——`INS-0107~0110`（107 Pz Bgd）、`INS-0204~0206`（Pz Crew Harder）、`INS-0303/0306`（Pz Crew Reinhold）9 枚是方框，可过轻桥。
- **1.16 的用户侧字段契约**：源库 `单位\units.json` 的 `pieces[]` 每枚可写布尔 `"armor_oval"`（`true`/`false`，缺省视为 `false`），
  只有画了椭圆的写 `true`。导入器 `tools/import_ins_data.py` 的 `normalise_unit()` 用 `as_bool()` 带成运行时的 `armor_oval`，但**只在源库写了这个键时才产出**
  （不然 686 枚全落一个 `false`，看不出谁没填）；改完用
  `python tools/check_ins_armor_oval.py --after-import` 对数，应报 `ARMOR OVAL OK`。
- **1.16 的兜底顺序**：`_is_armor()` 先看算子级 `armor_oval`（有键即以其为准，缺省 = 非装甲），1.16 判定只看这个；
  仅当旧存档/旧数据包整份都没有该键时，退回 `data/works/ins/unit_traits.json` 的 14 枚目检名单兜底（该 14 枚是 79 枚的子集）。
- **1.17 突袭**：固定付 2MP，忽略目标格地形花费；仍按 TEC 判定是否允许突袭。
- **2.1 空降**：DZ/LZ、空降点/滑翔点、散落、损失、Polder 着陆当回合不能移动/道路行军、弹药空投。
- **2.2–2.5**：XXX Corps 边界、配属装甲释放、43 师 DUKW、离图炮兵前两回合免观察。配属装甲解放前属 XXX Corps：不能攻击/突袭、受 XXX 边界，满足“有补给且在盟军移动阶段开始距空降师单位 3 格内”可作为 1.8a 的触发者；任一单位经过本师任一 DZ 即整师配属装甲解放，解放后脱离 XXX 边界，但必须始终在本师空降单位 10 格内才可攻击，10 格外只能向最近的本师空降单位移动（本师已无空降单位时无锚点可依）。规则未限制空降师 DZ/LZ 的位置，按默认口径，空降师/旅的 DZ/LZ 即使落在 XXX 边界外，第 30 军单位也可越界进入或攻击这些格（否则 101 师历史格 E59.30、E60.31、E58.31 在界外，配属装甲无法过 DZ 解放）。
- **3.1–3.3**：75/88 炮 Kill Roll 与选目标、预制桥爆破、德军增援最多偏移 3 个入场区。
- **4.0 胜利**　5.1 至 5.4 在最后一个盟军补给阶段检查从 Entry Area A 跨越 Neder Rijn 的 XXX Corps 补给线。若该线接通 Arnhem 城内的盟军空降单位，盟军获胜。否则德军获胜。
  - 检查完成时，`vp_ledger["ins_campaign_supply"]` 记录城内是否有空降单位、补给线是否接通。德军随后照常行动，双方完成最后一回合后按记录公布胜负。撤回至检查前会清除该记录。
  - 已过判定时点且没有记录的旧存档，终局需人工核对。见[主战役判胜测试](../tests/test_ins_campaign_victory.gd)。

## 代码边界

`GameState` 不再直接调用 `RostovTables` / `RostovProfile`，而是通过作品层 `WorkProfile` 取：

- 堆叠上限
- TEC 移动/道路 MP
- 战斗地形左移
- 炮击地形修正
- 突袭地形判定、突袭费用与 Exploit 资格
- 空袭值、观察员要求
- 补给源
- OOS 攻击倍率
- 重建资格
- 炮击每目标上限、Exploitation 是否允许

Rostov 的这些钩子仍由 `RostovProfile` 实现；15 个 headless 测试、INS 专规测试、通规/作品边界测试和 `test_layer_boundary` 均通过。

`InsProfile` 现在把 TEC/CRT 查询交给 `InsTables`：地形 MP、道路 MP、战斗地形左移、炮击修正、突袭允许、空降等级都从 `data/works/ins/tec.json` 读取；河流格边 +2MP、Sea Line 禁行、桥梁免费。地图库已把 `water_class=sea_line` 的 2672 条定向边写回 `sea_line`，并写入 34 条限重桥。渡口改为 `data/works/ins/map_ferries.json` 的 13 条两格中心连线（格边不再写 `ferry` token），其中 9 条跨两格、端点不相邻；`InsProfile.extra_movement_links()` 只在常规移动阶段把它们作为直连移动边，`movement_step_cost()` 收 0MP，内核按每条渡口独立结算每回合 4 个单位额度（`ferry_crossings["side|map:<ferry_id>"]`，双向合计；工兵渡口按 `side|eng:<uid>` 各自独立）并在过河后结束移动。`InsProfile.edge_cost()` 对 DUKW 收 1/3MP、限重桥禁装甲；跨水线攻击按 TEC 判禁攻或攻方 x1/2。`_工作文件/build_ins_map.py` 同时写出并校验渡口表，保留 `road_nb`/`rail_nb`/`bridge_nb`/`river_nb` 邻接缓存。

2026-12-09 起 `map.json` 增加桥型明细：`hexes[hx].bridges`（198 条实桥，双向 396 条）、`bridge_hex`（7 个印制整格桥，`A.49.7` 标 `full_hex_pontoon`），`meta.bridge_db` 汇总 normal 181 / light 17、按 route 39/129/30。规则层仍只读 `hexsides` token（`bridge`/`light_bridge`/`road_*`/`railroad`）：`light_bridge` 只由 `bridge_kind=light` 写入，`bridge_nb` 只统计实桥；`C.41.35 ↔ C.42.35` 按 `road=primary` 回填并补 `road_primary` token。`bridges.json` 的 16 座 catalog + 1 座 pontoon 已补 `bridge_kind`/`bridge_type`/`route`/`notank`/`map_bridge_id`/`catalog_id`，21 条 spans 全部绑定地图桥边。桥只有“存在 / 不存在”两种状态；盘面只画实桥，工兵架桥走 `engineer_works` 单独绘制。

2026-12-09 口径修正：桥按格边判，同一条格边同时有 `river` 与 `road` / `rail` 时自动视为同等级桥，`light_bridge`/`notank`/`manual` 例外；普通格单边有桥不要求整格桥。Enclosed 为格边全部 `sea_line` 且不是印制全桥格（地图外缘缺边按封锁边处理），该格不允许桥。实现下沉到 `InsProfile.is_full_hex_water_hex()`，默认 `WorkProfile` / 罗斯托夫返回 false。**2026-12-09 晚撤销候选桥层：** `map.json` 不再写 `bridge_candidates`，`meta.bridge_db` 不再有候选计数，盘面移除「候选桥」开关与虚线层；桥只保留实桥，工兵架桥另算。

INS-1.10a 的炮击已接执行层：`WorkBarrageSystem.declare_barrage()` 在目标首次结算前登记全部射击单位，首发烧结后拒绝追加；`InsProfile.barrage_result()` 按“修正骰 ≤ rating 或原始 1”判 DG，`barrage_kill_rule()` 提供黄标 4–6、75/88 5–6（射手选目标）、其他 6 的无修正 Kill Roll，INS 允许 Kill Roll 消灭最后一步。没有 UI 选择器时，`firing` 按最高印刷防御自动选，`target` 按堆叠顺序自动选；正式选择器待地图/UI。

单位库导入时有两个刻意的归一化：远程单位的首值按 Barrage Rating 存入 `barrage`，`attack` 置 0（INS-1.9 炮兵不能参加地面攻击）；无 MA 的 13 个单位保留 `movement_raw: "Na"` 并置 `movement: 0`，同时写 `movement_na: true`。剧本里 `within` 半径、off-map、未解析单位片段全部保留在 `pendingSetup`，不在导入时强行落在锚点格；进入游戏后 `w/i N` 组先按印刷锚格逐单位起堆，初设阶段把本方所有可改放算子用青柠描边，玩家双击堆叠选择具体单位、再点青柠格改放；顶栏右侧「自动初设」可一键散开本方。

注意：炮击、空袭、DG、天气、重建、VP 是作品专规，不是 SCS 1.8 通规。炮击/空袭的计数、声明、掷骰与 DG/Kill Roll 已由 `scripts/works/barrage_system.gd` 执行，`GameState` 只保留 `barrage_targets()` / `declare_barrage()` / `resolve_barrage()` / `air_targets()` / `resolve_air_strike()` 委托；天气、重建、VP 仍按 profile 钩子逐步下沉。`WorkProfile` 基类不再提供 `rating-2` 或 `axis/soviet` 之类作品默认值。

## 规则来源

- `E:\Project_SCS\It_Never_Snows\数据库\专规\INS_v1.1.json`
- `E:\Project_SCS\It_Never_Snows\数据库\专规\INS_Errata.json`
- `E:\Project_SCS\It_Never_Snows\数据库\专规\INS_OoA.json`
- `E:\Project_SCS\It_Never_Snows\数据库\专规\INS_Tables.json`
- `E:\Project_SCS\It_Never_Snows\数据库\单位\units.json`
- `E:\Project_SCS\It_Never_Snows\数据库\剧本\INS_Scenarios.json`
- `E:\Project_SCS\It_Never_Snows\数据库\图表\INS_TEC_v3.json`

`tools/import_ins_rules.py` 只读规则源，生成 `rules.json`；`tools/import_ins_data.py` 只读单位/剧本/表格源，生成 `units.json`、`scenario_5_*.json`、`tec.json`、`crt.json`、`ooa.json`。两个脚本都不会读取或改写地图、图片；`import_ins_data.py` 也不会生成 `map.json`。

## 验证

```powershell
python E:\Project_SCS\SCS\tools\import_ins_rules.py
python E:\Project_SCS\SCS\tools\import_ins_data.py
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_ins_rules.gd
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_ins_data.gd
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_ins_fixes.gd
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_ins_polish_history.gd
```

测试覆盖：条款筛选、勘误、堆叠、突袭、DG/OOS、炮击 Kill 规则、空袭、空降点数/散落/损失、道路行军、渡口/架桥、补给区、增援偏移、胜利条件、`InsProfile` 钩子；5.5–5.12 剧本空袭骰数/除数/单方限制、5.9–5.11 历史方案 T4+ 仅弹药空投、5.2 波兰旅 T4/T8 历史批次、波兰旅 DZ `A45.05/A39.11` 盘面二选一与选后批次重排、入场区入场当回合道路行军豁免；单位计数/侧别/远程单位攻击归零/Na MA、12 个剧本与 pending 初设、TEC 地形值、CRT 行列、OoA 计数。
