# SCS（Godot 4.7 / Android 横屏）

SCS 1.8 通规内核 + 作品专规的可运行外壳，入口是**主菜单**：选模式 → 选作品 → 选剧本 → 进盘面。当前可开局的是《Rostov '41》四个剧本（2.1–2.4）与《It Never Snows》十二个剧本（5.1–5.12；默认 5.4，第一本双方都已上图）。罗斯托夫 2.1《Fritz on the Don / 弗里茨在顿河》（1–14 回合，36 批增援）、2.2《Fritz On The Mius / 弗里茨在米乌斯河》（1–4 回合，沿用 2.1 初设）、2.3《Fritz Grabs Rostov / 弗里茨夺取罗斯托夫》（7–14 回合，德军 3 空袭）、2.4《Soviet Counterpunch / 苏军反击》（11–14 回合，自动严寒，苏军 1 空袭）；INS 5.4《Sept 20 High Water Mark / 9 月 20 日高水位》（6–17 回合，空降开局）。

![896×414 主页](docs/screenshot-menu-896x414.png)

## 运行

- Godot 4.7.2（GL Compatibility）。
- 编辑器打开 `E:\Project_SCS\SCS`，运行主场景 `home.tscn`（`project.godot` 的 `run/main_scene` 已指向主页）。
- 命令行：`E:\godot\Godot_v4.7.2-stable_win64.exe --path E:\Project_SCS\SCS`
- 设计分辨率 896×414，Android 横屏；桌面窗口默认 2 倍。

## 主菜单

```
主页 ─┬─ 单人游戏 ─┬─ SOLO（双方都由你操作）
      │            └─ PVE（选一方自己指挥，AI 执另一方）
      ├─ 多人游戏 ─┬─ 联机大厅（建房 / 房号 / 两席 / 房主开局）
      │            └─ PVP 同机（两人共用一台设备，按阶段交替）
      └─ 设置（全屏 / 界面缩放 100–125–150% / 盘面填色 柔和–清晰–浓显 / 重置）

模式 → 作品选择 → 剧本选择 → 盘面，Esc 回主页
```

- 联机大厅照《斯摩棱斯克》的房间模型：房号 6 位、房名、房主与对手两席，席位填满后由房主开局。**传输层未接入**，房间只在本机，空席位用「AI 补位」或「本机双人」填充；详见 `docs/lobby.md`。

- 作品选择按数据完整度放行：`map.json` 在才给「可开局」；缺地图的作品灰显并标注「待完成」，点不进去。
- 剧本选择：左边剧本列表（编号 / 英文名 / 中文名 / 回合段），右边本剧本简报——回合段与时间/天气、先手方、双方在场单位数、增援批次、空袭架次、VP 目标表（逐处名称与分值、合计）与胜负阈值。简报只读剧本 JSON，开局仍走剧本数据本身。
- 开局上下文（作品 / 剧本 / 模式）由主页在 `add_child` 前写入 `main.tscn` 的 `work_id`/`scenario_id`/`game_mode`；盘面据此加载作品数据与地图，起始镜头落在先手方兵力最多的格（平手取靠地图中心的一格）。
- 底栏右侧显示 `侧别 · 时间/天气 · 选中格 · 模式`，Esc 退回主页并保留全部选择。
- 设置写入 `user://settings.cfg`：全屏、`content_scale_factor`（100/125/150%）、盘面填色档位（`soft` 柔和 / `clear` 清晰 / `bold` 浓显，默认清晰）。填色档位同时管可移动范围、可放增援格、撤离格与撤退/推进落点的填色浓度和同色描边，数值表在 `board.gd` 的 `FILL_STYLES`，盘面未显式指定档位时跟随设置。

## 编辑器插件（Godot AI MCP）

- `addons/godot_ai` 为 Godot AI v4.4.2，`project.godot` 已启用 `res://addons/godot_ai/plugin.cfg`，并注册运行时 `_mcp_game_helper` 自动加载。
- 用 Godot 编辑器打开工程后，底部/侧边 **Godot AI** dock 会自动启动 MCP 服务；默认 HTTP 端口 8000，需要 `uv`（首次会用 `uvx godot-ai==4.4.2` 拉取服务端）。
- 该插件用于让 MCP 客户端检查场景、改节点/属性、跑测试和读取运行中游戏的截图；游戏本身的 headless 测试不依赖它。

## 操作

- 单击六角格选中整堆；左侧面板只摆算子图面（攻防移都印在算子上），不再写名称与数值行；减损单位显示背面算子。
- **移动 / 进击**：选中堆叠后，整片可进入范围用淡绿色填充，不画黄色外轮廓。**点哪走哪**：点范围内任意一格，算子沿最省路径逐格滑过去，MP 没花完就保持选中可以接着点，MP 花完自动收手。**双击落点**则一路走到该格停下并结束该单位移动。移动后若旁边有满足条件的突袭目标，以红环标出，点击直接结算突袭（整堆每阶段一次、目标每阶段一次、结算后移动结束）。
- **战斗**：点自己的堆叠即选中（再点取消），可以同时圈中多处堆叠，盘上每处一圈琥珀色选中环；只有**与全部选中堆叠共同相邻**的敌格才标红。点击红色敌格先开**指派进攻单位**窗：当前选中的堆叠默认勾上，周围能打到目标的友军堆叠也会列出，可逐个算子或点组标整堆增减，随时按「取消」退回；按「确认指派」后才显示右侧预判卡（战力比与整列战果）和左下「目标胜算」，再按「掷骰」结算，确认后不可取消。掷骰后按 7.1 先守方后攻方，依次开**指派损失**→**选择撤退**；该侧被打光就不开撤退，攻方没退格才开**选择推进**。
- **回合记录轨**：地图左下印刷的 14 格 Turn Record Chart 跟着局面走——当前格套琥珀框，格内右下角盖一枚 `GE_TURN` / `SU_TURN` 圆标，随活动方翻面；每格把本剧本该回合的援军到场数摆在印刷的 Reinforcements 行（左德右苏，单位数）。点任意格，地图上方小卡按编成逐行列出该回合双方援军与入场区；没有援军的格留空。
- **炮击**：点敌方目标格，左侧列出可炮击炮兵；点一门炮兵只是选中（琥珀框），再按面板底部「炮击 →」才开火，同格可以换炮继续打。
- **空袭**：点顶部带双方飞机贴图的空袭按钮进入空袭模式，盘面紫色高亮合法目标，左下出现可关闭的紫色模式条；再点紫色敌格结算。
- 拖动平移；滚轮缩放（手机上双指捏合），盘面不放 `− / ＋` 按钮。
- 只有罗斯托夫 41 有会变的天气：顶栏用原版 `Clear / Freeze / Mud` 标记贴图（`assets/markers/Clear.png` 等），鼠标停留或手机长按弹出天气卡（当前天气、回合与生效规则），不再单列状态条，也不再用 `☀ / ❄ / ☂` 字符画天气。原模块三张图同像素（状态字是文字层），这里保留原底图、只重写红条文字，三种天气才真正可分。其余三作天气恒为 Clear，不显示“晴”：AFB 显示 `6日`（每回合 6 天）、空降猎兵显示 `昼间 / 夜间`（5/8/11/14 夜间停飞）、不下雪显示 `首日 / 上午 / 下午`（偶数回合上午，空投只在第 1 回合与上午回合）。这些文字芯片同样可点开一张紧凑说明卡。
- 战斗、炮击、空袭结果走**地图中上方的小结果卡**：标题 + 手绘骰面，骰子先翻滚再落定，正文随后淡入，约 3.6 秒自隐，点一下就收。战斗卡先各列攻守双方的总攻/总防，骰子下面是战力比（含地形左移后的列），再下面是这一列在 2d6 上可能出现的全部结果。不再开整屏模态框（只有换手、开局失败和游戏结束还用带按钮的窗口）。

## 界面风格

- 地图满铺，**没有上下通栏边框**：顶栏是左上角一条浮动圆角胶囊（时间/天气、`第 N / M 回合`、`★ VP`、红底阶段、空袭按钮），右上角一枚 `☰` 回主菜单。空袭按钮用双方各自的飞机标记贴图（`assets/markers/GR_AIR.png` / `SU_AIR.png`），不画文字符号。
- 六角网格默认不叠加：扫描图已经印了网格，直接用原图；`board.show_grid` 仅在需要调试叠加层时打开，且只画视口内的格。可达范围与高亮只遍历自己的格集，不再为几十个格扫全图 11006 格。
- 左侧堆叠卡是深色圆角卡，顶部整条棕红标题栏（★ + 标题 + ×），下方深色内嵌算子区只摆真实算子图，一排放得下就一放，放不下换行。
- 进击阶段带 Exploit 条、能行动的单位在格子上沿顶点亮一颗琥珀点，提示这支部队本阶段还能动。
- 左下角只在确认指派后浮一条「目标胜算」。
- 右下角是浮动工具条：`控制区`（同时铺双方 ZOC：德军橙红、苏军蓝，双色重叠的格既在德军也在苏军控制区）、`VP`（默认开，VP 目标格黄点）、`补给`（绿色补给网 + 琥珀断补格）三个开关 + 绿色「结束阶段 →」。
- 控制区是算出来的，不是贴图：单位 DG / 断补 / 减损到印值不足 1 就停止投送控制区，单位移动、被消灭、战后推进也立刻改图层——每次刷新都会重算两侧 ZOC。
- 行动中状态（空袭模式）以左侧可关闭的紫色胶囊呈现。
- Pixso 设计稿对应帧：`01 · 移动盘面`、`02 · 炮击目标`、`03 · 战斗目标`、`04 · 空袭模式`；主页体系在 `05 · 主菜单` 页（`01 · 主页`、`02 · 单人模式`、`03 · 多人模式`、`04 · 作品选择`、`05 · 剧本选择`、`06 · 设置`）。
- 主页与盘面共用一套 token：深色卡 `#191510`、描边 `#443622`、琥珀 `#D8A34A`、棕红 `#7C3623`、绿色确认 `#2E6B3C`；主页背景用作品地图压暗，切作品时随之更换。

## 分层

```
scripts/core/hexgrid.gd      # 平顶 odd-q 几何，格号/邻格/距离/环
scripts/core/series_rules.gd # SCS 1.8 通规常量：ZOC/突袭/取整/阶段骨架/结果种类
scripts/core/game_state.gd   # SCS 1.8：回合/阶段/ZOC/移动/堆叠/突袭/战斗/损失/撤退/推进/进击/补给/格控
scripts/works/work_profile.gd # 作品层契约（不是通规）：侧别、阶段序、表格与专规开关
scripts/works/barrage_system.gd # 炮击/空袭作品层执行器：计数、目标门禁、掷骰与效果
scripts/core/work_registry.gd # workId → profile
scripts/works/rostov/profile.gd  # 罗斯托夫专规：堆叠、天气、空袭值、补给源边缘、重建
scripts/works/rostov/tables.gd   # 作品表格接口：TEC 移动、战斗左移、炮击地形修正
scripts/works/ins/profile.gd     # 不下雪专规钩子 + 已导入单位/剧本/TEC/CRT 数据层
scripts/works/ins/rules.gd       # 不下雪专规查询：条款/勘误/空降/道路行军/工兵/胜利
scripts/works/ins/tables.gd      # 不下雪 TEC/CRT 查询：地形 MP、战斗/炮击修正、突袭、空降等级
scripts/ui/board.gd          # 盘面绘制、缩放/平移、命中测试
scripts/ui/action_panel.gd   # 行动面板、战报、按钮门禁
scripts/ui/home.gd           # 主页与主菜单：模式、作品、剧本、设置，写启动上下文
scripts/net/lobby.gd         # 联机大厅的房间模型：房号、房名、两席、模式推断（本机房间表）
scripts/core/work_catalog.gd # 已装作品/剧本清单；能否开局看 map.json 是否存在
scripts/core/app_settings.gd # 全屏、界面缩放与盘面填色档位，存 user://settings.cfg
scripts/app.gd               # 外壳：接 work/scenario/mode 启动参数，装配与行动流
```

数据分三层：

- `data/series/scs-1.8.json`：只放通规常量（ZOC +2MP、突袭 2MP、标准取整、阶段骨架、结果种类、OOS 效果），由 `SeriesRules` 读取；`GameState` 的 EZOC 花费、战斗比取整、ZOC 门槛、撤退 EZOC 损失、补给阻断、突袭 ZOC 禁令和 OOS 防御/移动/炮击/ZOC/进击都走这里；OOS 攻击仍由作品 `oos_attack_multiplier()` 决定（INS 为 0）。
- `data/works/rostov/`：单位、地图、TEC、CRT、剧本、作品元数据。**表格归作品**，core 不写列名/地形名/表值。
- `data/works/ins/`：`work.json`、`profile.json`、`rules.json`、`units.json`（686 单位）、`scenario_5_1`–`5_12.json`、`tec.json`、`crt.json`、`ooa.json`、`map.json`（11006 格 / 66036 条定向格边，含 road/rail/bridge 邻接）、`entry_areas.json`（A–L 共 12 区；B 为补定 `E_Top.1.35`，标 `inferred`）。
- Autumn for Barbarossa 的作品条款、官方勘误、图表索引与源数据校勘可在专规集中查阅。 [Autumn for Barbarossa 专规集](data/works/AFB-专规集.md)
- 源数据库：`E:\Project_SCS\Rostov_41\数据库`、`E:\Project_SCS\It_Never_Snows\图片素材\map\_数据库`；导入脚本 `tools/import_ros.py`、`tools/import_ins_rules.py`、`tools/import_ins_data.py`；INS 地图按 `_数据库/map_hexes.json` + `map_edges_v2.json` 生成 `map.json`，贴图由 `_stitched/INS_map_full.png` 缩到 4096 宽。

## 不下雪专规与数据接入（地形已接）

- 已接：`INS-1.0–1.17`、`INS-2.0–2.5`、`INS-3.0–3.3`、`INS-4.0`，以及 `APP3–APP6`、`APP8–APP11`；16 条勘误一并入库。
- 已导入：686 个单位（盟军 327 / 德军 359）、5.1–5.12 共 12 个剧本、13 类地形 TEC、11×7 CRT、APP1/APP2 到场表。
- 已结构化：堆叠 4（全格桥 1、Entry Area A 豁免、舟桥单位不占堆叠）、仅 Exploit 单位可突袭、突袭固定 2MP 且忽略目标地形、DG/OOS 效果、空袭 4/2 与 10/5 上限、空降点数/散落/损失、道路行军 12 格上限、渡口 4 单位、工兵架桥 4–6、德军增援偏移 3 个入场区、XXX Corps 补给 5 格与胜利条件。
- 地图已接：`map.json` 11006 个 on-map 格、66036 条定向格边，键为 `A.47.14` / `E_Top.1.35`（图幅.列.行）；`GameState` 加载时把整张邻接表交给 `HexGrid.configure()`，邻格、方向、像素距离都走库里的 `nb`/`cx,cy`，不再用单幅 `col.row` 公式。Rostov 不配置邻接表，仍走原公式。
- 初设已接：剧本里的 `A47.14` / `E20.17` 由 `InsProfile.normalize_hex()` 转成库键；E 幅按行号分 `E_Bot`（0–16）/ `E_Top`（18–53），印刷图边外一格的 `B16.35` 退到同幅最近格。5.4 的 69 个具体格单位先落图；`pendingSetup` 里的 `w/i N` 组进入**初设阶段**：316 个单位先按印刷锚格逐单位起堆，当前方所有可改放算子以青柠描边；双击地图上的锚格堆叠，在左侧堆叠面板里选择具体单位，地图以青柠色高亮该单位半径内的合法改放格，点高亮格只移动这一枚。顶栏右侧「自动初设」可自动散开本方，德军先、盟军后，全部确认后才进入第 6 回合空降阶段。5.4 合并重复组后为 73 组、316 个组内单位，合计 385 个单位（盟军 210 / 德军 175），5.1/5.3 同样进入初设阶段。
- 半径初设是**在锚格基础上的逐单位调整**：`GameState.setup_candidates(index, unit_id)` 只按这一枚单位计算可改放格，多锚点（如 `B19.33, B20.31, or B22.30`）取各锚半径并集，`on road` 条目只保留道路格；过滤图外、敌军占据、该单位不可进入的格。初始超堆叠允许（玩家在移动阶段疏散），Full Hex Bridge 不再因为“组内多于 1 单位”整体排除，单枚可在此起堆或改放；印刷锚格本身若因桥/沿路限制不在候选内，仍作为该单位的当前格保留，但只能向外改放、不能改回。PVE 的 AI 方逐单位把仍在锚格的单位散到空格，SOLO/热座双方手动；`no_unit_groups`（DZ 标记）、`ambiguous_hexes`（多锚点）和 `group_all` 仍未展开。
- 回合记录轨已接：INS 的印刷轨是 **17 回合双行**（1–9 在上、10–17 在下，单格 150×110、横距 166.5、行距 130，首格 6756,6809），与 Rostov 的 14 格竖排不同；当前格套琥珀框、活动方小圆标放格右下，`reinf_band=false` 不盖印刷日期/天气。
- 入场区已接：源图橙色圆标映射到最近 on-map 格，A 为盟军南缘 `E_Bot.1.13`，C–L 为德军；同字母可多格（C/D/E/I/J/K 均多格）。B 的橙圆在全图 59 个橙色组件和 38 个大标中均未找到，按 59 Inf Div / KG Klemm 自西北进入补定 `E_Top.1.35`，`entry_areas.json` 标 `inferred:true`、`markers:[]`，不冒充印刷标。德军补给从 B–L 的 Entry Area 格向外 trace；盟军空降师从固定 DZ/LZ trace，XXX Corps 从 A 的 5 格道路网 trace，切断时照常标 OOS。
- 5.4 规则已接：固定 DZ/LZ `A.45.5`（1 Pol Abn）、`B.2.32`（82 Abn）、`E_Top.59.30`（101 Abn）；德军弹药 30、三个空降师各 8、XXX Corps 无限；21 批增援（已剔除 turn 6 已在初设中的 27 个单位，另含 Turn 10 KG Heinke）；VP 4.0 为阿纳姆 0/1 目标，只有 XXX Corps 实时 trace 通到 `A.49.6` 且城中有盟军空降单位才记 1。阿纳姆 `A49.06` 按印刷初设保留 5 个单位（超过普通 4 上限），不在载入时自动分散；玩家须在移动阶段自行移开，移动阶段结束仍超堆叠才按 1.5 处理。
- 仍缺/近似：B 无印刷橙圆；`w/i N` 以印刷锚格逐单位起堆、玩家按单位在半径内调整（不是历史玩家自选格数据）；XXX Corps trace 已单独剔除 Prepared Bridge/Light Bridge/Ferry；5.1–5.3 的 campaign 空降批次仍需按 OOA 细化。
- 规则查询入口：`InsRules`；表格入口：`InsTables`；作品钩子入口：`InsProfile`；`GameState` 通过作品层 `WorkProfile` 取侧别、阶段序、堆叠、TEC、空袭、补给、OOS、突袭、天气修正与损失 VP 等差异。
- 分层纪律：SCS 1.8 通规只有流程、ZOC、移动、堆叠、增援、突袭、战斗、损失、撤退、推进、进击、补给、格控。炮击、空袭、DG、天气、重建、VP 是 ROS/INS 专规；`WorkProfile` 基类不再提供这些规则的默认值。炮击/空袭的计数与执行流已下沉到 `WorkBarrageSystem`，`GameState` 只保留委托接口；DG 清理已改由 `WorkProfile.on_cleanup()` 决定，多地形最优聚合已改由 `hex_combat_shift()` / `hex_barrage_mod()` 决定；天气/重建/VP 仍按 profile 钩子逐步下沉。
- INS 的 `phaseOrder` 已能映射到核心 `Phase`（含空降、道路行军、DG 清理）；空降阶段能进、能结束，`InsProfile.resolve_air_drop()` 已按 2.1d 做方向/距离/滑翔调整/出图/地形等级/损失/EZOC 判定，并暴露 `GameState.resolve_air_drop()`；当前 5.4 空降单位已预先上图，所以默认剧本的空降阶段是零操作。顶栏另有弹药芯片（德军 30、空降师 8/8/8、XXX ∞）和 `★ 0/1` 阿纳姆 VP。

## 已实现

- 回合/玩家回合/阶段顺序由 `WorkProfile.phase_order()` 提供；Rostov 德军仍有前置炮击阶段，苏军只有公共炮击阶段，核心不再按轴心/苏联分支。
- ZOC：攻击力≥1 且非 DG/OOS；进入 EZOC +2MP；EZOC 阻断补给；撤退时整堆每进入一个 EZOC 格合计损失 1 步。
- 移动：TEC 地形（含 `(a)` `(c)` `[x]` `ot` 脚注）、河流格边、桥梁、严寒跨大河 +2MP、EZOC +2MP、3.1e 至少走一格；道路/铁路格边按 TEC 1/4、1/2 MP 计算。INS：River +2MP（DUKW 1）、Sea Line 禁行（桥/道路/铁路可过，DUKW 3）、渡口 0MP 但过河后结束移动、限重桥禁装甲。
- Rostov 堆叠 3；超堆叠按作品规则处理（Rostov 1.2a 整堆 DG；SCS 4.0a 默认消灭超额单位）。
- 战斗：2d6 CRT、标准取整攻防比、TEC 地形左移、河流/桥梁攻方减半（由 `WorkProfile.can_attack_across_edge()` / `attack_across_edge_multiplier()` 回答）、先结算防御方、A/D/r 结果、步损分配、整堆撤退、战后推进。
- 突袭：TEC `overrun` 列判定（Open 可、Road/Track/Railroad `ot`、Hills/City/Swamp/Village 不可）、目标格地形进入花费≤2MP、另付 2MP、阶段开始不在 EZOC、整堆每阶段一次、目标每阶段一次、结算后移动结束。
- 炮击：炮兵射程/观察员、每炮每回合一次、每目标每阶段最多 3 次、TEC 炮击修正、DG 炮兵按半值、减损、最后一步不被炮击消灭；执行与计数在 `WorkBarrageSystem`。
- 空袭：Rostov 苏军仅公共炮击阶段，1 次；目标 3 格内有友军；执行与计数同样在 `WorkBarrageSystem`。
- INS 炮击：1.10a 的 DG / Kill Roll 已接；同一目标格必须先声明全部射击单位才能结算，黄标 4–6、75/88 5–6（射手选目标）、其他 6；INS 的 Kill Roll 可消灭最后一步；空袭 4/2 按黄标炮击结算。
- 专规：严寒（大河可跨、沼泽 2MP、德军装甲攻防减半、德军炮击上限掷骰/2 向上取整）、泥泞（双方炮击上限掷骰/2、空袭最多 1、无进击/无突袭、摩托化攻方减半、撤退与推进 1 格）、DG/OOS 效果、补给源边缘、VP 地点与德军满编装甲损失扣分。
- INS 地形数据库：六幅拼接图 16955×7394 缩到 4096×1786 贴图，逻辑坐标仍按 16955×7394；11006 格、66036 条定向边，`HexGrid` 邻接表 + 像素立方坐标距离，跨图幅移动/战斗不再靠行列推算。5.4 的 69 个具体格单位先落图，`w/i N` 的 316 个单位按印刷锚格逐单位起堆、玩家在初设阶段可按单位自由改放，合计 385（盟军 210 / 德军 175）；全部确认后从盟军第 6 回合空降阶段开始。
- 罗斯托夫四剧本初设：2.1 68 个在场单位（36/32）+ 36 批 94 个增援；2.2 沿用 2.1 初设、只收第 2–3 回合的增援；2.3 122 个在场单位（61/61）+ 第 7/9/10 回合 12 批增援；2.4 138 个在场单位 + 3 个 Dead Pile 装甲营（计入 VP 损失）。
- 骰点：2d6 / 1d6 走 `GameState.roll_2d6()` / `roll_d6()`，`load_work(work, scenario, seed)` 的 seed=0 每局重新随机，非 0 复现同一骰序；`tests/test_dice.gd` 用 6 万次取样做卡方检验。
- 撤回：移动与结束阶段都会压一步快照（`push_undo` / `undo`，深拷贝可变状态，约 0.25 ms/次，栈上限 24）；**任何一次 d6 都会清空撤回栈**，所以掷骰之后一步都退不回去（落子无悔）。换手不清栈：交给对面后、对面还没掷骰之前，仍可以把交出去的阶段收回来（PVE 里就是 AI 半回合没掷骰时）。盘面右下「撤回」按钮，桌面另有 Ctrl+Z。

## v0 明确限制

- **地形数据已接入 v2 地形库**：主地形、聚落（City/Village）、河流/海缘、道路/铁路、桥梁格边和 18 个记录框去格均来自 `Rostov_41/图片素材/map/_数据库`。`terrain_status` 仍保留库内的逐格目检状态；不再使用 `auto-v0`。
- **地图纹理运行时降采样**：源图 5610×3630 超过部分 Android GLES 设备 4096 上限；启动时按最长边 4096 重采样，仍按原始地图坐标绘制。
- **补给源是入口区近似**：德军西/西北边缘、苏军东/南边缘，不是印刷 Entry Area A–H 的精确格。
- **空袭值按 4 处理**（ROS 空中打击标记的印刷值待从算子确认）。
- **VP**：Rostov 采用“进入 3 + 控制 15 / 仅进入 5”的拆分；德军损失只扣满编装甲（2 步、非 Recon）；苏军在西 Krinka/Mius 河以西的扣分未实现；多格地点“同时控制”按“曾经全部进入”近似。
- **单位步数**：115 个单位为单步单位，按规则本来就没有背面图；47 个双步单位的背面图全部存在。盘面减损红点只用于双步单位的 `step_loss`。
- **战斗/炮击提交**：ROS-1.6e 与 INS-1.10 都要求同一目标格的全部炮击单位在首发结算前声明。`WorkBarrageSystem.declare_barrage()` 已实现该门禁并在 INS 启用；Rostov v0 仍逐次结算，声明 UI 待补。INS 的正式声明 UI 也待地图到位。
- **道路行军**：INS 1.12 的资格/12 格上限只有规则查询和阶段位，尚无独立道路行军交互与自动路径；当前该阶段直接结束，不替代普通移动。
- **突袭/战斗的堆叠选择**：v0 自动用相邻全部可攻击单位；堆叠内单位不能分别攻击不同目标。
- **增援入场区取印刷字母所在格**：`map.json` 的 `entry_letter` 有 13 枚印刷标定，`entry_areas.json` 直接以这些格为入场格（同字母多枚圆标取并集），不再向外扩邻域。通规 5.0c 的沿边缘 10 格 / 内陆 5 格外溢只在入场格被封锁时由内核触发。换图或发现锚点偏移时重跑 `tools/build_scenarios.py`。增援到场自动放置（同格优先 3 堆叠、满了换格），未放下的批次挂到下一回合再试并进日志。
- **罗斯托夫 2.2 的「苏军在西 Krinka/Mius 河以西每单位 -1 VP」未实现**：需要河线连通区判定，当前只在剧本 JSON 的 `victory.rulesText` 里保留原文，未进算分。

## 数据再生成

```powershell
python E:\Project_SCS\SCS\tools\import_rostov_terrain.py
python E:\Project_SCS\SCS\tools\import_ros.py
python E:\Project_SCS\SCS\tools\import_ins_rules.py
python E:\Project_SCS\SCS\tools\import_ins_data.py
```

`import_rostov_terrain.py` 从 v2 地形库生成 `data/works/rostov/map.json`，并在首次运行时把源库 13 对顿河边统一为 `major_river`。`import_ros.py` 的地图入口也改为调用该导入器，避免全量导入时退回 `auto-v0`。`import_ros.py` 会重建 `data/works/rostov/*.json`、复制地图和 209 张算子图。`import_ins_rules.py` 只重建 `data/works/ins/rules.json`；`import_ins_data.py` 重建单位、12 个剧本、TEC/CRT 与 OoA，不生成地图，也不在导入时把 `within` 半径初设强行落格；运行时由初设阶段先按锚格逐单位起堆、再允许玩家按单位在半径内改放。

## 回合流程

苏军先手，一段完整回合是「苏军全阶段 → 德军全阶段」，阶段顺序由 `RostovProfile.phase_order()` 给出，泥泞天气会删掉进击阶段：

```
苏军：增援 → 移动 → 炮击 → 战斗 → 进击 → 补给 → 清理
德军：增援 → 德军炮击 → 移动 → 炮击 → 战斗 → 进击 → 补给 → 清理
```

推进只有一个入口 `GameState.end_phase()`，界面只有右下角那一个「结束<阶段> →」按钮，文字与禁用状态随阶段变。进入补给阶段会自动打开补给罩（绿=可补给、亮绿=源点、琥珀=断补），第 14 回合德军清理结束即 `game_over`，弹窗按德军计分板给胜负并直接回主菜单。

阶段界面按阵营隔离：自己的半回合里，点敌方堆叠只有一圈格框、不弹详情卡（炮击目标卡也只给守方 D 值与地形）；只有 SOLO 因为一人控两方，才允许看敌方卡并在换边时弹一次交接窗。各阶段的规则要点、玩家操作、界面反馈与代码入口见 `docs/rostov-turn.md`。

## PVE 应答 AI

主菜单选「PVE」后先选阵营（苏军 / 德军），AI 自动执另一方：玩家结束自己的半回合，AI 就自己走完炮击、移动、战斗、补给、清理，逐拍刷新盘面，结束只在顶部出一行自隐的提示（`德军 · 炮击 3 · 战斗 7 · 移动 36`，不弹窗、不挡盘面）。玩家执德军时 AI 执苏军，会在开局先走那半个回合。它只调 `GameState` 的公开接口——也就是玩家点的那几个动作——骰子、补给、DG、VP 全在规则层，所以不会越权。AI 每阶段的具体取舍和「手动 / 自动」分工表见 `docs/pve-ai.md`。

## 测试

```powershell
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_core.gd
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_barrage_system.gd
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_cleanup.gd
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_play.gd
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_turn.gd
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_rules.gd
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_tables.gd
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_rostov_map.gd
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_steps.gd
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_overrun_rules.gd
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_ins_rules.gd
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_ins_data.gd
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_core_layer.gd
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_layer_boundary.gd
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_series_rules.gd
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_home_menu.gd
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_ui_smoke.gd
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_turn_flow.gd
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_ai.gd
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_combat_preview.gd
```

`test_series_rules.gd` 校验 `data/series/scs-1.8.json` 能被 `SeriesRules` 读取，且只含通规常量：无炮击阶段、无堆叠默认值、无 DG 效果；同时校验 `GameState` 持有同版本 series。
