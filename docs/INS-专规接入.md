# It Never Snows 专规接入说明

2026-12-04 · 工程 `E:\Project_SCS\SCS` · 规则版本 INS v1.1

## 这次接了什么

只接 **专规规则层**，不接单位、地图、TEC/CRT、剧本初设与 5.x 剧本。

| 内容 | 位置 | 状态 |
|---|---|---|
| 专规正文 1.0–4.0 | `data/works/ins/rules.json` | 已入库 |
| 规则附录 APP3–APP6、APP8–APP11 | 同上 | 已入库 |
| 勘误 16 条 | 同上 `errata` | 已入库 |
| 作品元数据 | `data/works/ins/work.json` | 已入库 |
| 结构化专规开关 | `data/works/ins/profile.json` | 已入库 |
| 专规查询 | `scripts/works/ins/rules.gd` | 已实现 |
| 作品 Profile | `scripts/works/ins/profile.gd` | 已实现 |
| 作品注册 | `scripts/core/work_registry.gd` | 已实现 |
| 作品层 Profile 契约 | `scripts/works/work_profile.gd` | 已实现（不是通规基类） |
| 回归测试 | `tests/test_ins_rules.gd` | 61 项检查通过 |

未入库：5.x 剧本、APP1/APP2 到场表、APP7 缩写、单位库、地图、TEC/CRT、DZ/LZ 与 Entry Area 精确格。  
因此当前工程**不能把 INS 当作可玩剧本启动**，只能作为专规层与后续数据接入的底座。

## 已结构化的专规

- **1.1 回合顺序**：盟军有 Air Drop；双方有 Road March、Barrage、Movement、Combat、Exploitation、Supply、DG Removal。阶段序已能映射到核心 `Phase`（`airDrop`/`roadMarch`/`dgRemoval` 都有枚举），但空降与道路行军的具体执行流程仍待地图/单位数据。
- **1.3b 铁路**：铁路不算道路。
- **1.5 堆叠**：默认 4；Full Hex Bridge 1；Entry Area A 豁免；已架桥的舟桥单位不计堆叠；移动/进击阶段结束超堆叠消灭，撤退后超堆叠 DG；超堆叠不得突袭。
- **1.6a 突袭资格**：仅黄色 Exploit 单位可突袭。
- **1.6b MA Na**：不能道路行军/移动，被迫撤退消灭，无 ZOC。
- **1.6c 工兵**：德军 Pioneer 视为 Engineer。
- **1.7 DG**：攻/防/移动/炮击减半，无 Exploit、无 ZOC、不能道路行军、不能执行工兵职能。
- **1.8a 补给**：德军西/北/东 Entry Area；盟军空降师 DZ/LZ；XXX Corps 5 格道路追溯、不能用轻桥/渡口/预制桥；空降师在联通后可改用 XXX Corps 补给。
- **1.8b 炮兵弹药**：德军一个池、盟军三个空降师池；黄色炮兵每炮消耗 1 点；能走 XXX Corps 补给的炮兵无限弹药。
- **1.9 间接射击**：炮兵无 ZOC、不能参加地面攻击；射程按格数；无 LOS。
- **1.10 炮击**：每炮每回合一次；同一目标必须先声明全部炮击单位再结算；DG 后逐次 Kill Roll；黄标 4–6、75/88 5–6 且射击方选目标、其他 6。
- **1.11 空袭**：盟军 2d6 上限 10、德军 1d6 上限 5；盟军只能瓦耳河以南、德军只能以北；空袭视为 Barrage Rating 4/2，不需观察员、不耗弹药。
- **1.12 道路行军**：需在道路格、非 DG/OOS、不叠堆（入场区例外）、距敌至少 3 格；不能进入敌邻格、不能跨预制桥、不能测试桥梁；空降当回合最多 12 格。
- **1.13–1.16 桥/渡口/工兵**：Full Hex Bridge 堆叠 1；Enclosed hex 仅 DUKW 可过；渡口每回合 4 个单位、仅移动阶段；工兵需在移动阶段开始时相邻且非 DG；舟桥 4–6 成功；轻桥禁止装甲。
- **1.17 突袭**：固定付 2MP，忽略目标格地形花费；仍按 TEC 判定是否允许突袭。
- **2.1 空降**：DZ/LZ、空降点/滑翔点、散落、损失、Polder 着陆当回合不能移动/道路行军、弹药空投。
- **2.2–2.5**：XXX Corps 边界、配属装甲释放、43 师 DUKW、离图炮兵前两回合免观察。
- **3.1–3.3**：75/88 炮 Kill Roll 与选目标、预制桥爆破、德军增援最多偏移 3 个入场区。
- **4.0 胜利**：盟军必须在最后盟军补给阶段建立从 Entry Area A 跨越 Neder Rijn、可供 Arnhem 城内空降单位使用的 XXX Corps 补给线；否则德军胜利。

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

Rostov 的这些钩子仍由 `RostovProfile` 实现，行为与提交 `beb6b5b` 保持一致；原有 7 个 headless 测试、INS 专规测试、通规/作品边界测试和 `test_layer_boundary` 均通过。

`InsProfile` 目前对 TEC/CRT 的查询返回中性值（地形 MP 1、战斗/炮击修正 0、突袭允许），因为 INS 的地图与表格数据尚未接入。等 `data/works/ins/tec.json`、`crt.json`、`map.json`、`units.json`、剧本初设到位后，再实现 `InsTables` 并替换这些中性值。

注意：炮击、空袭、DG、天气、重建、VP 是作品专规，不是 SCS 1.8 通规。当前 v0 仍由 `GameState` 承载其执行流，profile 只回答规则判定；这些系统后续要下沉到 `scripts/works/<work>/`，不能留在 core。`WorkProfile` 基类不再提供 `rating-2` 或 `axis/soviet` 之类作品默认值。

## 规则来源

- `E:\Project_SCS\It_Never_Snows\数据库\专规\INS_v1.1.json`
- `E:\Project_SCS\It_Never_Snows\数据库\专规\INS_Errata.json`

`tools/import_ins_rules.py` 只读上述源文件，生成 `data/works/ins/rules.json`；不会读取或改写地图、单位、图片、剧本。

## 验证

```powershell
python E:\Project_SCS\SCS\tools\import_ins_rules.py
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_ins_rules.gd
```

测试覆盖：条款筛选、勘误、堆叠、突袭、DG/OOS、炮击 Kill 规则、空袭、空降点数/散落/损失、道路行军、渡口/架桥、补给区、增援偏移、胜利条件、InsProfile 钩子。
