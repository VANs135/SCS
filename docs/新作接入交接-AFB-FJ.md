# 新作接入交接：Autumn for Barbarossa / Fallschirmjäger

> 更新时间：2026-12-14
> 仓库：`E:\Project_SCS\SCS`
>
> 本轮只重写了 FJ 段（第三节）并按现状复核；AFB 段（第二节）仍是 2026-12-11 的记录，未在 2026-12-14 复核，引用前请先跑 `tests/test_afb_work.gd`。
> 旧版本段里“FJ 全部未跟踪 / 空降池国籍错误 / 空降空运未接入 / 回合顺序未核对”四条已经全部关闭，见 3.2–3.3。

***

## 一、状态总览

| 项目 | Autumn for Barbarossa（AFB） | Fallschirmjäger（FJ） |
| --- | --- | --- |
| workId | `autumn-for-barbarossa` | `fallschirmjaeger` |
| 数据目录 | `data/works/afb/` | `data/works/fj/` |
| 作品层 | `scripts/works/afb/` | `scripts/works/fj/` |
| 剧本 | 1 本（5.0） | 3 本（5.1 / 5.2 / 5.3） |
| 单位 | 214 | 416 |
| 地图 | 已完成，`afb.png` | 已完成，`fj.png`；1916 格，62×35 |
| 默认作品 | 否 | 否（默认仍是 `rostov-41`） |
| Git | 已提交 | 已提交 |
| 可玩性 | 可开局 | 可开局（三本剧本均可） |
| 阻断问题 | 无 | 无 |

***

## 二、Autumn for Barbarossa（AFB）

> 本节保留 2026-12-11 的记录，2026-12-14 未复核。结构未变，仍可按下文入口维护。

### 2.1 已完成并提交

- `work.json`、`map.json`、`units.json`、`scenario_5_0.json`、`tec.json`、`crt.json`、`entry_areas.json`、`markers.json`、`rules.json`、`air.json`、`victory.json`、`profile.json`。
- 作品层：`profile.gd`、`rules.gd`、`tables.gd`。
- 专规执行：1.3 地形 / 道路与复合地形；1.5 堆叠 3 与阶段末超堆叠；1.6–1.7 进击、DG、ZOC；1.8 补给与德军切断苏军补给源；1.9 / 1.9a / 1.9b 空袭、点名、拆分；1.10 守备队；1.11 补充兵与留存结转；2.0–2.1b 希特勒撤编；4.0–4.1 VP 与格控；5.0 初设、G 区德军入场、道路行军入场；五项官方勘误落点。

### 2.2 验收

| 测试 | 结果 | 说明 |
| --- | --- | --- |
| `tests/test_afb_work.gd` | 134 PASS / 0 FAIL | 专规数据与执行层 |
| `tests/test_ui_afb_air_split.gd` | 6 PASS / FAILS=0 | 拆分窗：默认 0、选 1 后收窗、二次决定被拒 |
| `tests/test_work_modules.gd` | AFB 全 PASS | 装配声明、默认剧本、模块路径 |

### 2.3 AFB 已知问题（不阻断）

1. 用户侧文档 `README.md`、`data/works/AFB-专规集.md` 按纪律不由开发方覆盖或提交。
2. `test_ui_afb_air_split.gd` 会打印 `No loader found for res://assets/counters/afb_b_*.png`，判定仍为 `FAILS=0`。原因是 `.godot` 缓存缺背面图 `.import` 元数据，用编辑器打开一次即消失。
3. 全量回归口径见 `_工作文件/r99_all_tests.log`，不要用“应该能跑”代替实际结果。

### 2.4 AFB 交接入口

- 专规说明：`data/works/AFB-专规集.md`（用户侧文件，只读参考）。
- 数据包：`data/works/afb/`；作品层：`scripts/works/afb/`。
- 测试：`tests/test_afb_work.gd`、`tests/test_ui_afb_air_split.gd`。
- 规则源：`E:\Project_SCS\Autumn_for_Barbarossa\数据库\`。

***

## 三、Fallschirmjäger（FJ）

### 3.1 现状

| 内容 | 位置 | 状态 |
| --- | --- | --- |
| 作品声明 | `data/works/fj/work.json` | workId、3 剧本、默认 5.1、8 个专规模块、`stacking: 4`、`rulesReady: true` |
| 地图 | `data/works/fj/map.json`、`assets/map/fj.png` | 1916 格，62 列 × 35 行，全部 on_map |
| 单位 | `data/works/fj/units.json`、`assets/counters/fj/` | 416 枚，正面 / 背面 / 能力字段齐备 |
| 剧本 | `scenario_5_1.json` / `5_2` / `5_3` | 三本均 `playable`，德军与荷军初设、增援、胜利条件齐全 |
| 表格 | `tec.json`、`crt.json`、`victory.json`、`airdrop.json` | TEC 23 行、CRT 2–14 行 91 个结果、§4.0 计分、机场与空运 |
| 入场区 | `entry_areas.json` | A11、B8、C18、D19、E1、F12，共 69 格 |
| 作品层 | `profile.gd`、`tables.gd`、`rules.gd`、`airdrop.gd`、`fire_support.gd`、`air_support.gd`、`special_units.gd`、`engineers.gd` | 全部在 `work.json` 的 `modules` 登记 |
| 装配 | `WorkRegistry` 自动发现 | 未改装配层；默认仍是 `rostov-41` |

### 3.2 已关闭的旧阻断项

| 旧编号 | 旧问题 | 现状与证据 |
| --- | --- | --- |
| P0-1 | 空降池把荷兰步兵当德军伞兵 | 池子按国籍 + 建制 + 算子唯一性重建：5.1 24 排（I/1、II/1 八连）、5.2 18 排、5.3 60 排，另有 5.3 水上飞机 3 排。`test_fj_work.gd`、`test_fj_campaign.gd` 逐条核对数量与落点 |
| P0-2 | 空降 / 空运未接入盘面 | `scripts/works/fj/airdrop.gd` 已实现 2.5 伞降、2.6 空运、2.4 水上飞机、1.8 防空、Ju-52 点数池、2.5g 第三回合起先飘散；`profile.gd` 的 `make_airdrop()` 返回实例，`airDrop` 阶段真正进入 |
| P0-3 | 回合顺序没有权威依据 | 已按原版规则书第 1 页 Turn Sequence 逐条核对，见 3.3；代码顺序与原文一致 |
| P1-1 | 机场 CAP/Max 未提取 | `airdrop.json` 的 `airfields` 已带容量：Waalhaven 12/16、Ypenburg 12/16、Valkenburg 8/12、Ockenburg 6/8；`test_fj_work.gd` 覆盖“到 Max 允许、超 Max 拒绝” |
| P1-2 | 地图格数口径待复核 | `map.json` 的 `meta.hex_count` 与 `hexes` 键数一致，均为 1916；`test_fj_work.gd` 断言载入 1916 格 |
| P2-1 | VP 未实现 | `profile.gd` 的 `compute_vp()` 按 §4.0a–f 记账（桥、机场、损失、俘虏、炼油厂、交通线、增援组、撤离），`test_fj_campaign.gd` 覆盖三本剧本判胜 |
| P2-3 | 剧本专规只作文字保存 | 5.1 的“不掷空中支援、德军每回合 2 架 Ju-87b”落到剧本 `airSupport` 字段并由 `test_fj_printed_rules.gd` 断言；其余专规按条款进入 `rules.gd` / `special_units.gd` / `engineers.gd` |
| P2-4 | 重复编号缺口清单 | 三本剧本的 `counterGaps` 为空，`duplicateSetupRefs` 已按同型未使用算子补齐 |

### 3.3 回合顺序（原版第 1 页核对）

原文德军玩家回合：Unit Reorganization → Air Activities（Air Availability Determination、Air Attacks、Seaplane/Paradrop/Air Landings、AA Fired Recovery）→ Movement → Barrage → Combat → Exploitation → Supply（第 3 回合起）→ DG Removal → Air Supply Head Removal（仅夜间回合）。

荷军玩家回合在同一骨架上多一步“第 3 回合起舰艇撤离掷骰”，且第 15 回合不执行。

代码对应：

- `profile.gd` 的 `phase_order()` = `reorganization → preBarrage → airDrop → movement → barrage → combat → exploitation → supply → dgRemoval`，与原文逐段一致；
- 夜间空投补给站移除在 `on_cleanup()` 里、DG 移除之后执行，对应原文末项；
- 第 1、2 回合双方都没有补给阶段（德军 2.1a、荷军 3.1b），由 `phase_enabled()` 统一关闭。

### 3.4 数据规模与来源

- 规则：The Gamers 2001 年版 5-08（`Fallschirmjager.pdf`）、勘误 `fjerrata.pdf`、辅助表 `FJ_PlayerAid.pdf` 与本地 `SCS-FJ_v1_35` 模块；`work.json` 记了规则书 sha256。
- 地图与格边：编辑器源库 `Fallschirmjäger/图片素材/map/_数据库/_terr`，经 `tools/sync_fj_map.py` 同步。地形只由编辑器决定，作品层只解释效果。
- 单位：源库 416 枚算子，一血单位不登记背面；两步单位才有 `back_*` 与 `back_image`。
- 剧本：5.1 穆尔代克与多德雷赫特桥梁，5.2 海牙，5.3 全战役；开局与历史落点以原文为准。

### 3.5 测试与验收

当前 `tests/` 下 10 个 FJ 专项测试全部 `fails=0`：

| 测试 | 覆盖 |
| --- | --- |
| `test_fj_work.gd` | 数据包、三剧本装配、空降池、机场容量、Ju-52 池、UI 名册结算 |
| `test_fj_air_window.gd` | 空降名册常开、无折叠按钮、AI 侧不露出、AFB 不受影响 |
| `test_fj_printed_rules.gd` | 印刷专规：空中弹幕与共享 AA、常备弹幕、运河架桥、俘虏与黄金、重编、卡车载运、列车与炮兵 |
| `test_fj_tables.gd` | TEC / CRT 逐格与 Krad 突袭资格 |
| `test_fj_tracks.gd` | 十枚标记、十五张回合卡、点击浮窗、撤销与终局 |
| `test_fj_tutorial.gd` | 教学推演：桥梁、渡口、两条胜负路线 |
| `test_fj_den_haag.gd` | 5.2 海牙剧本 |
| `test_fj_campaign.gd` | 5.3 全战役与净分判定 |
| `test_fj_special_ui.gd` | 舰艇、黄金、战俘等专规窗口 |
| `test_fj_pve.gd` | 基础 PVE：AI 落初设、报增援、双行空袭窗 |

门禁与全量回归结果记在 `_工作文件/r99_all_tests.log`；提交前必须是 `FAIL=0 ERR=0`。

### 3.6 已知缺口（不阻断）

1. **渡口表当前为 0 条**：2026-12-13 同步时源库导出为空，旧包的 37 条没有回填。渡口规则由独立测试样例覆盖，地图上的渡口要等编辑器重新导出。
2. **33.22 与 32.23 的水陆口径**：5.3 在 33.22 部署 O-23/O-24，该格当前没有整水或部分水域标记；32.23 的地面单位原先会被兼容读取判为整水。2026-12-16 已按用户裁定把 32.23 改为 Open（2 条封锁边 + 3 条大江边），并把「红色格边＝未架桥大江边」写进同步管线（舰艇可沿红边航行，地面仍按禁止通行）。33.22 保持城市格，无格号例外。
3. **7 个只有 `partial_water` 的水格被 §3.3a 过滤**：58.24、58.27、59.21、59.22、62.00、62.01、62.02，数据库未改；其中 59.21 有道路边，其余无海/大江可用边。
4. **用户侧文件**：`data/works/FJ-专规集.md` 是用户侧说明，按纪律不由开发方覆盖。

### 3.7 关键文件

- 作品声明：`data/works/fj/work.json`
- 地图 / 单位 / 剧本 / 空运：`data/works/fj/{map,units,scenario_5_*,airdrop}.json`
- 作品层：`scripts/works/fj/`
- 专规说明：`data/works/FJ-专规集.md`
- 规则与实装核对：`docs/FJ-规则与实装核对.md`（规则条款、交互、关闭项与源库记录）
- 地图同步与差异记录：`docs/FJ-地图同步核对.md`；历史快照：`docs/FJ-地图改动核对.html`
- 同步工具：`tools/sync_fj_map.py`；版次核验：`tools/check_fj_edition.py`

***

## 四、共同交接事项

### 4.1 纪律

- 作品差异只写作品层；不改 `WorkProfile` 基类默认值、不改 `data/series/scs-1.8.json`、不在 `GameState` 加 `work_id ==` 分支。
- 临时探针、导入器、日志、截图只放 `_工作文件`，不提交。
- 不跑 `ai-selfplay`；不推远端；`*.gd.uid` 不提交。
- 新作品不标 `default: true`；默认作品仍是 `rostov-41`。

### 4.2 常用命令

```powershell
# 单测
& 'E:\godot\Godot_v4.7.2-stable_win64_console.exe' --headless --path 'E:\Project_SCS\SCS' --script res://tests/test_work_modules.gd
& 'E:\godot\Godot_v4.7.2-stable_win64_console.exe' --headless --path 'E:\Project_SCS\SCS' --script res://tests/test_fj_work.gd

# 全量（固定写 _工作文件\r99_all_tests.log）
pwsh -NoProfile -File 'E:\Project_SCS\SCS\_工作文件\run_all_no_ai.ps1'

# 三道门禁
pwsh -NoProfile -File 'E:\Project_SCS\SCS\tools\check-layer-edges.ps1'
pwsh -NoProfile -File 'E:\Project_SCS\SCS\tools\check-master-discipline.ps1'
pwsh -NoProfile -File 'E:\Project_SCS\SCS\tools\check-series-provenance.ps1'
```

### 4.3 提交前检查

1. `git status --short`：只含本轮作品的数据、作品层、必要测试与文档；
2. 清掉未跟踪的 `*.uid`；
3. 全量日志末行必须是 `FAIL=0 ERR=0`；
4. 三道门禁无新增违规；
5. 不提交 `README.md`、`data/works/*-专规集.md`、`_工作文件` 下的临时产物。

***

## 五、一句话结论

**AFB 与 FJ 都是可开局作品。** FJ 的空降 / 空运、防空、Ju-52、机场容量、胜利点、舰艇、黄金、战俘、PVE 与双方 UI 隔离均已落地，回合顺序已按原版规则书第 1 页核对；剩下的只是地图侧待编辑者确认的水陆口径与渡口重导出，不阻断推演。