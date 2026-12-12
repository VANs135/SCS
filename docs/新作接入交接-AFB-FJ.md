# 新作接入交接：Autumn for Barbarossa / Fallschirmjäger

> 更新时间：2026-12-11
> 仓库：
>
> `E:\Project_SCS\SCS`
> 当前 HEAD：
>
> `75360bc`
>
> （AFB 四项修复）
> 本轮新增：AFB 已完成；FJ 数据包与作品层已落地但
>
> **未提交、未完成专规闭环**
>
> 。

本文用于把两个新作品交给后续开发者或 Agent。先看状态表，再按作品的 “阻断问题” 往下做。所有结论以仓库现状和实际测试输出为准，不含推测。



***

## 一、状态总览



| 项目     | Autumn for Barbarossa（AFB） | Fallschirmjäger（FJ）  |
| ------ | -------------------------- | -------------------- |
| workId | `autumn-for-barbarossa`    | `fallschirmjaeger`   |
| 数据目录   | `data/works/afb/`          | `data/works/fj/`     |
| 作品层    | `scripts/works/afb/`       | `scripts/works/fj/`  |
| 剧本     | 1 本（5.0）                   | 3 本（5.1 / 5.2 / 5.3） |
| 单位     | 214                        | 358                  |
| 地图     | 已完成，`afb.png`              | 已转换，`fj.png`；格数待复核   |
| 默认作品   | 否                          | 否（默认仍是 `rostov-41`）  |
| Git    | 已提交至 `75360bc`             | **全部未跟踪**            |
| 可玩性    | 可开局；专项测试通过                 | **只能加载，不能正常开局打德军**   |
| 阻断问题   | 无                          | 空降 / 空运未接入、空降池国籍错误   |



***

## 二、Autumn for Barbarossa（AFB）

### 2.1 已完成并提交



* `work.json`、`map.json`、`units.json`、`scenario_5_0.json`、`tec.json`、`crt.json`、`entry_areas.json`、`markers.json`、`rules.json`、`air.json`、`victory.json`、`profile.json`。

* 作品层：`profile.gd`、`rules.gd`、`tables.gd`。

* 专规执行：


  * 1.3 地形 / 道路与复合地形；

  * 1.5 堆叠 3、移动 / 进击阶段末超堆叠处理；

  * 1.6–1.7 进击、DG、ZOC；

  * 1.8 补给与德军切断苏军补给源；

  * 1.9 / 1.9a / 1.9b 空袭、点名、拆分；

  * 1.10 守备队；

  * 1.11 补充兵与留存结转；

  * 2.0–2.1b 希特勒撤编；

  * 4.0–4.1 VP 与格控；

  * 5.0 初设、G 区德军入场、道路行军入场；

  * 五项官方勘误落点。

* 最近提交：`75360bc AFB 1.11/1.9b: carry replacements, split decided at the air roll, errata/designer text`。

### 2.2 验收结果



| 测试                               | 结果                           | 说明                      |
| -------------------------------- | ---------------------------- | ----------------------- |
| `tests/test_afb_work.gd`         | 134 PASS / 0 FAIL            | 专规数据与执行层                |
| `tests/test_ui_afb_air_split.gd` | 6 PASS / FAILS=0             | 拆分窗：默认 0、选 1 后收窗、二次决定被拒 |
| `tests/test_work_modules.gd`     | AFB 全 PASS                   | 装配声明、默认剧本、模块路径          |
| 全量无 AI 回归（2026-12-12）              | `3950 PASS / 1 FAIL / 0 ERR` | 唯一失败为已修正的 Rostov 2.3 天气断言；相关测试复跑通过 |

### 2.3 AFB 已知问题（不阻断）



1. **用户侧文档未提交**：`README.md` 有修改，`data/works/AFB-专规集.md` 未跟踪；按纪律不得由开发方覆盖或提交，交接时保留原状。

2. **背面图导入缓存**：`test_ui_afb_air_split.gd` 会打印 `No loader found for res://assets/counters/afb_b_*.png`，但测试判定仍为 `FAILS=0`。原因是当前 `.godot` 缓存里缺少部分背面图的 `.import` 元数据；用编辑器打开一次或执行 Godot 导入后应消失。不要把它误判为规则失败。

3. **全量回归口径**：2026-12-12 首轮无 AI 全量为 `3950 PASS / 1 FAIL / 0 ERR`；唯一失败是 Rostov 2.3 的天气断言，已按 Turn Record Chart 回滚并复跑 `test_scenarios`、`test_rostov_special` 通过。最终只改了 AFB profile 的边判定守卫，`test_afb_work`、`test_ui_afb_air_split`、`test_work_modules` 已复跑通过；整套未在最后这版重跑。

### 2.4 AFB 交接入口



* 专规说明：`data/works/AFB-专规集.md`（用户侧文件，只读参考）。

* 数据包：`data/works/afb/`。

* 作品层：`scripts/works/afb/`。

* 测试：`tests/test_afb_work.gd`、`tests/test_ui_afb_air_split.gd`。

* 规则源：`E:\Project_SCS\Autumn_for_Barbarossa\数据库\`。



***

## 三、Fallschirmjäger（FJ）

### 3.1 已落地（未提交）



| 内容   | 文件                                                   | 现状                                                  |
| ---- | ---------------------------------------------------- | --------------------------------------------------- |
| 作品声明 | `data/works/fj/work.json`                            | workId、3 剧本、默认 5.1、modules 声明                       |
| 地图   | `data/works/fj/map.json`、`assets/map/fj.png`         | 61 列 × 35 行；从 `_terr` 工作版转换，格边由 `map_edges.json` 合成 |
| 单位   | `data/works/fj/units.json`、`assets/counters/fj/`     | 358 枚；正面 / 背面 / 能力字段已映射                             |
| 剧本   | `scenario_5_1.json` / `5_2` / `5_3`                  | 只有荷兰初设与荷兰增援；德军为空                                    |
| 表    | `tec.json`、`crt.json`                                | TEC 23 行、CRT 2–14 行                                 |
| 入场区  | `entry_areas.json`                                   | A–F 共 68 格                                          |
| 补给   | `map.json` 的 `supplySources`                         | 荷兰 10 个 Orange Supply 源                             |
| 标记   | `markers.json`、`assets/markers/fj/`                  | 68 张                                                |
| 空降数据 | `airdrop.json`                                       | 有池子与历史空降点，但**内容有错**，见 3.2                           |
| 作品层  | `scripts/works/fj/profile.gd`、`tables.gd`、`rules.gd` | 堆叠 4、DG、OOS、地形 / 格边、炮击修正、Ju‑52、AA 上限、前两回合德军无补给等钩子   |
| 装配   | `WorkRegistry` 自动发现                                  | 未改装配层；默认仍是 `rostov-41`                              |

`tests/test_work_modules.gd` 中 FJ 的 9 项装配检查全部 PASS，`fails=0`。

### 3.2 阻断问题（P0）

#### P0-1 空降池国籍错误，不能直接用于开局

`data/works/fj/airdrop.json` 里的 `paradrop` 是按源剧本的 `counter_ids` 原样抄的，而源匹配器把荷兰步兵当成了德军伞兵。实测：



| 剧本  | `paradrop` 数量 | 前几个 unitId                           | 问题                         |
| --- | ------------- | ------------------------------------ | -------------------------- |
| 5.1 | 7             | `C100,C101,C102,C111,C126,C129,C130` | 全部是荷兰单位，不是德军伞兵             |
| 5.2 | 4             | `C274,C275,C277,C279`                | 只覆盖部分德军伞兵                  |
| 5.3 | 7             | `C277,C279,C285,C287,C337,C246,C230` | 混入 `C337/C246/C230` 等非伞兵单位 |

同时，源表按 “排” 计数，而算子按 “连” 计数：5.1 的 24 个伞兵排对应 I/1、II/1 的 8 枚连算子；5.3 的 60 个排对应 20 枚伞兵连算子。**不能按&#x20;**`qty`**&#x20;直接创建算子，也不能复用同一枚算子编号。**

修复要求：



* 只从 `nation == "ge"` 且 `type == "fj"` / 伞兵建制的算子中取；

* 按建制番号匹配（`I/1`、`II/1`、`I/2`、`II/2`、`7 FJR` 等），不按数组顺序；

* 同一枚算子在同一剧本只能出现一次；

* 池子数量以实际算子数为准，并在数据里标注 “印表排数” 和 “算子数” 两个口径。

#### P0-2 德军空降 / 空运根本没有接入盘面

现状：



* 三本剧本的 `units` 只有荷兰方：5.1 26 枚、5.2 70 枚、5.3 138 枚；德军 0 枚。

* `scripts/works/fj/profile.gd` 的 `make_airdrop()` 返回 `null`，所以 `airDrop` 阶段会被内核直接跳过。

* 2.5 伞降、2.6 空运、2.4 水上飞机、1.8 AA、Ju‑52 点数池都还没有执行层。

必须实现 `scripts/works/fj/airdrop.gd`，至少覆盖：



1. `_begin_air_drop()`：按剧本打开德军空降池；

2. 2.5a 落点合法性：Open / Orchard / Dunes，单格 ≤4 步；

3. 2.5b 落地后结算：City 掉 2 步、Village/Woods 掉 1 步、全水 / 桥格 / 敌占中止退回；

4. 1.8 AA：同格点数相加、每格上限 4；`aa_result` 的散射与 Ju‑52 / 步损；

5. 2.5g 第 3 回合起先散射一次；

6. 2.6 空运：昼间、机场无荷军、CAP/Max、Air Landing 表；

7. Ju‑52 轨 9→0 与损失记录；

8. 落地当回合只能移动 1 格、不能进击（Stadium Jumpers 例外）。

在模块完成前，**不能把 FJ 标成 “可玩”**。`WorkCatalog` 目前只看 “有地图 + 有剧本”，会把 FJ 误报为 playable，这是已知的外壳假阳性。

#### P0-3 回合顺序没有权威依据

`FJ_Rules_v1.0.json` 没有独立 Turn Sequence 条，`1.0` / `2.1` / `2.5` 父条 `text` 为空。`profile.gd` 现在用 SCS 标准四段加 `airDrop`：

`reinforcement → airDrop → movement → barrage → combat → exploitation → supply → dgRemoval → cleanup`

这是暂定顺序，**不是从规则书逐字核对过的结论**。交接后必须从 `文档\FJR2026_Rules.pdf` 的回合顺序页核对，再决定是否调整 `phase_order()`。

### 3.3 中低优先级问题



| 编号   | 级别 | 问题                      | 证据 / 影响                                                                                                   |
| ---- | -- | ----------------------- | --------------------------------------------------------------------------------------------------------- |
| P1-1 | P1 | 机场 CAP/Max 未提取          | `map_panels.json` 只有 Ju‑52 轨，没有四个机场的 CAP/Max；`airdrop.json` 机场项只有名称和格号。2.6 空运无法判超 CAP                     |
| P1-2 | P1 | 地图格数口径待复核               | `map_hexes.json` 的 `meta.count=1843`，但 `items` 实际 1916 条；`map.json` 生成时未按 `on_map` 严格过滤，需核对是否混入 off-map 格 |
| P1-3 | P1 | 全量回归与门禁未跑               | 当前 FJ 全部未跟踪，不能作为已验收交付；必须跑 `_工作文件\run_all_no_ai.ps1` 与 `tools\check-*.ps1`                                 |
| P2-1 | P2 | VP 未实现                  | `scenario_*.json` 只有胜利文本和档位；`profile.gd` 未覆写 `compute_vp()`，4.0a–4.0f 的 VP 记账未落地                          |
| P2-2 | P2 | 标记未接 UI                 | `markers.json` 已生成 68 张，但机场、桥、DG、OOS、VP、回合标记尚未在盘面 / 窗口接线                                                  |
| P2-3 | P2 | 剧本 `special_rules` 是源文本 | 5.1–5.3 的专规段落只作为文字保存，未转成可执行钩子                                                                             |
| P2-4 | P2 | 剧本初设的重复编号已规避，但缺 “缺口清单”  | 导入器会为重复引用寻找同型未使用算子；如果找不到就跳过，未在交付文件中列出被跳过的条目                                                               |

### 3.4 FJ 下一步顺序（建议直接照做）



1. **修&#x20;**`airdrop.json`**&#x20;池子**：按国籍 + 建制 + 算子唯一性重建；先把 5.1 的 8 枚 I/1、II/1 和 5.3 的 20 枚 7 FJR 核对正确。

2. **写&#x20;**`scripts/works/fj/airdrop.gd`：先打通 2.5 伞降 + AA + 落地损失，再补 2.6 空运。

3. **把&#x20;**`profile.gd`**&#x20;的&#x20;**`make_airdrop()`**&#x20;改为返回模块实例**，让 `airDrop` 阶段真正进入。

4. **核对回合顺序**：读 `FJR2026_Rules.pdf`，确认 `airDrop` 在移动前还是后、炮击在移动前还是后。

5. **补机场 CAP/Max**：从规则书 / 玩家辅助卡提取，写进 `airdrop.json` 的 `airfields`。

6. **补 VP**：实现 4.0a–4.0f，至少让 5.3 的五档 VP 可判。

7. **加测试**：

* FJ 数据加载与 358 枚算子引用；

* 空降池只含德军伞兵；

* 2.5a 非法地形拒绝、单格 >4 步拒绝；

* AA 每格 4 点上限；

* 前两回合德军无补给；

* 5.1 能落下 8 枚伞兵并进入移动阶段。

1. **全量回归 + 三道门禁 + 提交**；提交前清未跟踪 `.uid`，不提交用户侧 `README.md` 与 `data/works/AFB-专规集.md`。

### 3.5 FJ 关键文件



* 作品声明：`data/works/fj/work.json`

* 地图：`data/works/fj/map.json`、`assets/map/fj.png`

* 单位：`data/works/fj/units.json`、`assets/counters/fj/`

* 剧本：`data/works/fj/scenario_5_1.json`、`scenario_5_2.json`、`scenario_5_3.json`

* 空降池：`data/works/fj/airdrop.json`

* 作品层：`scripts/works/fj/profile.gd`、`tables.gd`、`rules.gd`

* 导入器（临时，不提交）：`_工作文件\import_fj.py`

* 冒烟脚本（临时，不提交）：`_工作文件\fj_smoke.gd`



***

## 四、共同交接事项

### 4.1 纪律



* 作品差异只写作品层；不改 `WorkProfile` 基类、`data/series/scs-1.8.json`、`GameState` 的 `work_id ==` 分支。

* 临时探针、导入器、日志只放 `_工作文件`，不提交。

* 不跑 `ai-selfplay`；不推远端；提交只提交本轮代码与数据。

* 用户侧改动：`README.md`、`data/works/AFB-专规集.md` 不得覆盖或提交。

* 新作品不标 `default: true`；默认作品仍是 `rostov-41`。

### 4.2 常用命令



```
# 单测
& 'E:\godot\Godot_v4.7.2-stable_win64_console.exe' --headless --path 'E:\Project_SCS\SCS' --script res://tests/test_work_modules.gd
& 'E:\godot\Godot_v4.7.2-stable_win64_console.exe' --headless --path 'E:\Project_SCS\SCS' --script res://tests/test_afb_work.gd
& 'E:\godot\Godot_v4.7.2-stable_win64_console.exe' --headless --path 'E:\Project_SCS\SCS' --script res://tests/test_ui_afb_air_split.gd

# 全量（固定写 _工作文件\r99_all_tests.log）
pwsh -NoProfile -File 'E:\Project_SCS\SCS\_工作文件\run_all_no_ai.ps1'

# 三道门禁
pwsh -NoProfile -File 'E:\Project_SCS\SCS\tools\check-layer-edges.ps1'
pwsh -NoProfile -File 'E:\Project_SCS\SCS\tools\check-master-discipline.ps1'
pwsh -NoProfile -File 'E:\Project_SCS\SCS\tools\check-series-provenance.ps1'
```

### 4.3 提交前检查



1. `git status --short`：确认只包含本轮 AFB/FJ 代码与数据；

2. 清掉未跟踪的 `*.uid`；

3. 全量日志末行必须是 `FAIL=0 ERR=0`；

4. 三道门禁无新增违规；

5. 不提交 `README.md`、`data/works/AFB-专规集.md`、`_工作文件` 下的临时产物。



***

## 五、一句话结论

**AFB 可以按已提交状态继续维护，当前没有规则阻断项；FJ 只是 “数据包 + 作品层骨架”，空降池内容错误且空降 / 空运尚未实现，不能当作已接入完成的作品对外提供。**