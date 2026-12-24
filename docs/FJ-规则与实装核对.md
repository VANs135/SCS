# FJ 规则与实装核对

2026-12-22 合并整理。**规则唯一口径：The Gamers 2001 年版专规 + 5-08 勘误**（`Fallschirmjager.pdf`、`fjerrata.pdf`、`FJ_PlayerAid.pdf`）；`FJ_Rules_v1.0.json` 是 2025 revised 源库，不作为本项目 FJ 的规则依据。旧盒所列 SCS 1.6 与项目共用的 1.8 有版本区别，作品层未替换共享通规。

**当前状态：已核对的条款与历史问题全部关闭。** 地图同步、格边与水域数据另见 [FJ-地图同步核对](FJ-地图同步核对.md)；[FJ-地图改动核对](FJ-地图改动核对.html) 是 2026-12-12 历史快照。

## 一、规则条款与实装落点

| 条款 | 要点 | 实装位置 |
|---|---|---|
| 1.1b | 红格边地面不可通行 | `tables.edge_terrain` → `Prohib. Hexside` mp=P |
| 1.1e | 多地形：移动取最高 MP、战斗取最利守方 | `terrain_mp` / `defense_in_multiplier` 取 max |
| 1.1f–g | 整格桥只有 31.19 / 6.25 / 6.26：出格攻击 ×1/4、防御 ×1/4；31.19 同时是 City，City 与整格桥修正相消（等效无修正），弹幕 -2 与城市 +2 抵消；6.25、6.26 按整格桥修正 | `attack_from_multiplier` / `defense_in_multiplier` / `hex_barrage_mod`；`test_fj_tables` 锁 `[3.0, 3.0, 0]` |
| 1.1i | 禁止格边仍可常规战斗、ZOC 照投 | `can_attack_across_edge` 恒 true；`projects_zoc_into` 走 `attack_entry_allowed` |
| 1.2 | 夜回合 5、8、11、14 为深蓝格，禁止空中活动 | `is_night` / 夜间阶段禁用 |
| 1.3 | 4 个单位；卡车/将官/金库/桥/空中/舰船不计；列车另明示不计 | `stacking_limit`=4；`counts_for_stacking` 排除 transport/leader/marker/ship/train |
| 1.4 | DG 攻 0、防 1/2、不能移/弹/AA、无 ZOC、不能进击 | `dg_*_multiplier`、`aa_units` 排除 DG |
| 1.5 | 断补攻防 1/2、炮兵不能弹幕 | `effects.oos.*`；`barrage_unit_allowed` |
| 1.7 | 每单位每回合 1 次、EZOC 内不能弹 | `barraged_turn` + `barrage_unit_allowed` |
| 1.7a | 逐单位掷骰、地形 DRM、5-6 掉一步 | `barrage_hex` 逐目标；`hex_barrage_mod`；`barrage_step_loss` |
| 1.7b | 荷兰持续炮击可撤标并在后续移动/进击阶段另布 | `fire_support.can_place_standing` / `remove_standing` 入口 |
| 1.7c | 炮兵可作普通战力、不能突袭 | `artillery_is_combat_unit`；`abilities.overrun=false` |
| 1.8a | AA 一回合一次、同格点数相加、4 点封顶、单发例外不耗次数且邻格 Stuka 不触发 | `fire_support.commit_aa`（`aa_points_capped`）；`air_support` 的 `mandatory` 只对目标格 |
| 1.8b | 特降/水上机降不吃 AA；非伞降补给头 scatter 即中止 | `_aa_targets` 跳过 `special`/SEA；`_resolve_order` 中 LAND 头命中即 abort |
| 1.8c | 命中即 scatter（空中弹幕/机场头改为中止）；损失表 3-4 掉 Ju-52、5-6 再掉一步 | `rules.aa_result`；`_resolve_order` |
| 1.8d | 方向骰 + 2d6 距离，再 3 格内微调或中止 | `_queue_scatter` |
| 1.9b | Stuka 目标格 4、邻格 2，邻格不掷损失 | `airSupport.aircraft`；`barrage_hex(..., adjacent=true)` 跳过损失骰 |
| 1.10a | 将官防 1、永不撤退/被俘于推进、不受弹幕与机降表损失 | `barrage_hex` 跳过 leader；`can_take_leaders`（卡车/舰船/金库不拦推进） |
| 1.10b | 将官不占堆叠、不受补给 | `counts_for_stacking`；`unit_supply_exempt` |
| 1.10c–e | 三将每回合各重整 1 次、EZOC 内不能重整；Winkelmann 同国籍 / Sponeck 22 LL Div 第 3 回合起；Student 无第 3 回合门槛，勘误 11 允许减编新 Ad Hoc 连 + 升级既有减编连同回合完成 | `special_units.reorganization_actions` / `reorganize`；`test_fj_printed_rules._reorganization` |
| 1.10f–k | 俘获条件、护卫不得为卡车/舰船、回合末无人看押即逃脱；女王/政府押到机场送德国，温克尔曼等不可运走并提示；德军将领押到 56.32/59.17 撤英且终局不再计荷军战俘分 | `capture_in_advance` / `end_player_turn` / `is_guard` / `transport_prisoners` / `_pow_disposal_hex`；胜利窗口 `rulesText` |
| 2.1a/3.1b | 1、2 回合无补给阶段（不是“断补”） | `phase_enabled` 在 turn≤2 摘掉 supply 段；`unit_in_supply` 不误报断补 |
| 2.2 | 突击单位突袭 ×2，全体突击再 +2；不适用常规战斗与防御 | `overrun_unit_multiplier`；`combat_roll_modifier(overrun=true)` |
| 2.3b | 每点运一枚（将官算一枚）、补给头按印面圆圈点数 | `_cost`；5/3 点数 |
| 2.4a/b | 水上机降仅第 1 回合、不花点、不吃 AA、不掷机降表、落地当回合正常 | SEA 分支 |
| 2.5a | 每目标格 4 步上限；落 Open/Orchard/Dunes | `paradrop_stack_ok`；`_resolve_landing` 水/整格桥即中止 |
| 2.5b | 落地格损失 City 2 / Village·Woods 1 / 水或敌占中止；落地当回合 1 格、不能进击、可突袭；Stadium 3 格且第 1 回合不能突袭 | `scatter_step_loss`、`movement_hex_limit`、`unit_exploitation_allowed`、`unit_overrun_allowed` |
| 2.5c–f | 特降仅第 1 回合、最多 3 格、不吃 AA、不掷损失、永不 scatter；村 2 排、体育场 1 排 | `placement` 的 `special` 上限；`_aa_targets` 跳过 |
| 2.5g | 第 3 回合起自动先 scatter；夜回合不跳 | `_process` 的 `initial` 段 + `is_night` |
| 2.6a–c | CAP/Max（Max 为 Ju-52 点）、超 CAP 加机降表修正、落地当回合正常 | `_resolve_air_landing`；`air_landing_modifier` |
| 2.7a | 第 10 回合起可连 1.28，须德军最后进入该格 | `supply_map_for` turn≥10 + `control_of==axis` |
| 2.7b | 头按印面 MP 射程供补、EZOC 加费、友军抵消 | `head_range` + `_supply_trace(limit)` |
| 2.7c/d | 夜末清头；敌单独占即移除、盟军不能用、头不能移动 | `on_cleanup`；`on_control_changed` |
| 2.8 | 装甲列车沿铁路撤退不消灭；被迫离开铁路线才消灭 | `retreat_eliminates_unit` 按撤退目标格是否接 RR 判定 |
| 2.9a–c | 仅运河格边、一格边一桥、作业需邻格边且不在 EZOC/持续炮击下、次回合翻面、永久；完工后按印刷桥处理：补给免运河附加、装甲可过/可突袭、不吞 overrun 运河修正 | `engineers._engineer_ready` / `canal_options` / `begin_movement`；`profile._supply_trace` / `movement_step_cost`；`game_state.edge_cost` / `attack_strength` |
| 3.1a | 盟军前两回合半 MA（舰船除外） | `movement_allowance` |
| 3.1c | 荷兰 1、2 回合可正常炮击（含空中弹幕） | 炮击段未按回合禁用 |
| 3.2a/b | 源归属看“最后占据/经过”，英军只连 55.32 | `_source_available`；`supply_map_for("uk")` |
| 3.3a–c | 舰船只走海/大河、无堆叠、荷兰移动阶段机动、第 3 回合起撤离骰 1-2 移除；仅受空中弹幕攻击；只有舰船的格不拦地面推进 | `_ship_water`、`movement_allowance`、`ship_withdrawals`、`combat_allows_advance` |
| 3.4a/b | 第 9 回合到、第 10 回合荷兰补给阶段卸载；未卸则荷兰炮兵全撤，不能连到卸货格者撤 | `unload_resupply_ship`、`_finish_resupply` |
| 3.5a–c | 卡车运载非进击单位、起点同格、邻敌格禁入、不参突袭；每步载一步、将官 1 步、金库 2 步；卡车不作常规防御、不吃步损/不随退，敌入格或孤立 EZOC 即毁 | `truck_actions`、`can_handle_gold`、`destroy_exposed_trucks`、`unit_defends`、`attack_block_reason`、`can_take_leaders` |
| 3.6 | 金库只由满编步兵连或卡车搬，MA 不受影响；装卸不耗 MP；开始同格或途经即可 | `can_handle_gold`；`movement_stops_at` 放行途经 |
| 3.7 | 荷兰移动阶段在 56.32 / 59.17 撤离、未撤离即被俘 | `can_evacuate`；`compute_vp` |
| 3.8a–c | 英军离 55.32 超 3 格即消灭、炼油厂第 5 回合、英空援仅第 7 回合 | `move_step_allowed`/`on_unit_retreated`；`destroyedRefinery`；`airSupport.britishTurn=7` |
| 3.9 | 法军按荷兰用，除原文点名“Dutch”处 | 数据层 nation=fr，规则按 allied 走 |
| 4.0a–f | 控制=最后占据/经过；桥两面对峙不给分；机场须无敌 AA 在射程；损失 10 排/5 点各 1 VP；撤离分档 2/1；桥/机场/人物/金库/炼油厂/交通线/增援组按表计分 | `_bridge_owner`、`field_controlled`、`compute_vp`；`victory.json` losses=10/5、evacuation 5→2 / 11→1 |

## 二、交互与装载口径

- **装载**：先在堆叠窗里选中卡车和可上车单位，再右键卡车；只保留已选中的上车项，不列出全堆叠所有乘客。
- **主操作单位**：卡车装人时主图是被载乘员（卡车缩到乘员算子右下移动力位置）；黄金被装时主图是承运的卡车/满编步兵连；卡车装 POW 时主图是同车的 Guard。
- **堆叠窗**：被载乘员、缩掉的卡车、黄金、POW 不再单独占一行，只在窗里留当前主图这一行；盘面保留整组选中，移动、可达范围、战损按全组计算。
- **卸载**：右键主图乘员或右键承运者/Guard 均可下车；卸下的乘客本阶段不能再自行移动（§3.5a）。
- **黄金接力**：A 装上黄金 → 移动 → 原地卸下（不耗 MP）→ B 走进该格自动捡起或接管；抵达 56.32 / 59.17 后右键承运者选「撤离黄金储备」。5.3 初始位于 32.18；5.1、5.2 无黄金。
- **卡车装黄金/俘虏**：黄金可装，占 2 步运输载重，满编卡车正好用完容量，走独立 `goldCarrier`、与普通乘员不混装；俘虏不能单独装车，卡车不能当 Guard，必须先装合法 Guard，卸 Guard 时连同其看押的 POW 一起放下。
- **战俘**：§§1.10f–k 与勘误 12，缴获后翻战俘面，随护卫移动、不占步损；解救或脱俘翻回正面。女王/政府押到任意机场自动送德国并提示；温克尔曼等其他战俘到机场会提示“不能由机场运走（1.10k）”；德军将领押到 56.32/59.17 撤离英国，移出俘虏表且终局不再给荷军加 POW 分。5.1–5.3 胜利条件窗口的“判定口径”已同步写入战俘与卡车口径。
- **卡车规则**：§3.5c 卡车不参与常规防御，右键/点击卡车格攻击会提示“卡车不进行常规防御：德军在移动阶段进入该格即自动消灭（3.5c）”；德军实际走进该格、卡车与他军同堆叠而退却/被消灭、或卡车单独留在 EZOC 时自动清掉卡车；同格卡车不增加防御，也不拦将官俘获与推进。
- **舰艇**：海陆混堆先点格再点堆叠栏内舰艇；仅荷军移动阶段沿连续海面/大河水域移动；整水可通行，部分水域须有 Sea/Major River 共用格边；普通河、运河和仅带 `partial_water` 标记的陆格不算航路。舰艇不占地面堆叠、不能运人、不分担地面防御/步损/退却；DG 时仍可航行但暂不能防空或炮击。第 3 回合起每荷军玩家回合每艘在场舰艇掷一次撤离骰，1–2 永久离场；第 5 回合 Wild Swan、van Galen 从北海入场；第 9 回合 De Twee Gezusters 和 Christian Cornelis 入场，第 10 回合荷军补给阶段在 8.28 / 15.35 卸货。
- **地图侧待编辑者确认**：33.22（O-23/O-24 初设格）当前无整水/部分水域标记，只能驶出不能驶回；28.17 所在 13 格水域与 34.23 所在 8 格水域不连通，34.23 的 MTB-51 不能进入北海主水域；两者是否沿岸线连续，以 [FJ-地图同步核对](FJ-地图同步核对.md) 的最新同步记录与地图编辑器核对为准。仅带 `partial_water` 而无 Sea/Major River 格边的陆地格由程序过滤（当前 7 格：58.24、58.27、59.21、59.22、62.00、62.01、62.02）。

## 三、已关闭问题与源库记录

### 代码/实装项（全部关闭）

| 编号 | 问题与结论 |
|---|---|
| K-1 | 装甲列车撤退：误报。只有 `retreat_next_hexes()` 为空、无合法铁路撤退格时才按 2.8 消灭；沿铁路撤退不消灭。 |
| K-2 | 金库途经即装：已实现进入金库格自动/可选装运，不再阻断移动；非满编步兵连/卡车仍不能携带。 |
| K-3 | 1.7b 持续炮击撤标后再布设：移动/进击阶段入口已开放，重放不重复结算首次弹幕。 |
| K-4 | 多门炮可打同一目标格：列所有可选炮由玩家选一门，不再以“只有一门”作门槛。 |
| K-5 | 仅舰船的格进入地面弹幕候选：已过滤 `ship` 地面目标，空中弹幕不受影响。 |
| K-6 | 1、2 回合 `unit_in_supply()` 返回 false：已改为“无补给阶段 = 不作判定”，返回 true。 |
| K-7 | 31.19 的 City + Full-Hex Bridge 例外并非死代码；保留抵消分支（City 与整格桥相消、弹幕 -2 与 +2 相消），测试锁定。 |
| K-8 | 防空拦截 UI：按“先高亮可拦截敌军格 → 点击选炮弹窗 → 选中炮高亮 → 有效点数累计、超 4 点部分无效”完成；固定 3/4/5 点组合与按钮可点用例。 |
| K-9 | 只剩舰船的格错误拦截地面推进：`combat_allows_advance()` 按 `unit_defends()` 过滤守军；全为舰船/卡车/金库/POW 的格视为无地面守军，地面单位可推进。 |
| K-10 | 卡车被当常规目标攻击“无效”：按 §3.5c 将卡车/金库从 `unit_defends` 排除，常规战斗与突袭目标给出规则提示；移动进入格、退却/消灭后检查、孤立 EZOC 自动消灭；卡车与将官同格时不再卡住推进/俘获。 |
| K-11 | 工兵桥只通移动、不通补给/装甲：已补 `_supply_trace` 免运河附加；`edge_cost`/`attack_strength` 把完工工兵桥视作 `bridge` 边，补给、装甲进入、突袭入口与 overrun 攻击修正均按印刷桥；尚未完工移走/退却即毁且桥池不返还、EZOC 起点禁建均有用例。 |
| K-12 | 战俘离图与将领：Student 组连不受第 3 回合限制（1.10e/勘误 11）；机场三俘只送走女王/政府，温克尔曼留场并提示；德军将领撤英后从 POW 表移除，避免终局给荷军重复计分；胜利窗口加 `rulesText` 说明战俘/卡车口径。 |

### 源库/数据侧（全部关闭）

- **D-1 5.3 第 9 回合增援**：源库拆成 C022 → `8.28 or 15.35`、C021 → `Any Sea hex`；运行时 `deTweeBerths` / `northSea` 已应用，`map_features` 登记两个泊位，`scenario_5_3.json` 同步拆成两个批次。规则依据 §3.4a。
- **D-2 C045 持续炮击标记图名**：源库 `FJ_Markers.json` 的 images.file 为 `du_bar_1-Pol_NB_f.png`，不靠改文件名；标记层按 `for_counter` 挂印面图，23 条 barrage 图全部可加载（`test_fj_tracks`）。
- **未应用源库解析副产物**：5.2 “72 Inf Rgt 条件空运（9x 8-6）”被误挂成 T9 轴心 E 入场；5.3 T11 轴心 E 的 `Units` 是占位行；5.3 T9 De Twee 条目重复 C022。运行时分别按条件空运、无此入场、单艘 C022 处理。
- **突击箭头（§2.2）**：源库 35 枚德军算子 `assault=true`（盟军 0 枚）；C299（11/III/16，4-6 步兵排）贴图目检确认有白色箭头，已在游戏单位给 C299、C299-2、C299-3 补 `assault=true` 与 `abilities.assault_bonus=true`；全量目检其余德军无漏标。游戏库 `assault=true` 由 82 增至 85（34 枚基面 + 48 枚派生 + C299 三件）。overrun 资格按通规 6.0/6.1a 与 FJ 排除项（炮兵 1.7c、防空 1.8、载货卡车 3.5a、空降当回合 2.5b、机降落地 2.6c）校验。

## 四、相关文档与工具

- [FJ-地图同步核对](FJ-地图同步核对.md)：当前地图同步管线、地形/水域口径、格边差异与源库指纹。
- [FJ-地图改动核对](FJ-地图改动核对.html)：2026-12-12 地图改动逐项核对历史快照。
- [新作接入交接-AFB-FJ](新作接入交接-AFB-FJ.md)：FJ/AFB 作品接入、测试与交接。
- [四作战役历史整理](四作战役历史整理.md)：四作战役历史与剧本胜负核对。
- `data/works/FJ-专规集.md`：用户侧维护说明，不覆盖。
- 工具：`tools/sync_fj_map.py`（地图同步/校验）、`tools/check_fj_edition.py`（2001 老版专规、战果、开局与计分核验，需 PyMuPDF）。