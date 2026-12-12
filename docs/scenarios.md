# Rostov '41 剧本包

四本剧本都是从源库 `Rostov_41\数据库\剧本\ROS_Scenarios.json` 机械生成的，不在引擎里写死任何一个剧本号。菜单只按 `work.json` 的 `scenarios` 列表出条目，点哪本加载哪本的 JSON。

## 四本剧本

| 号 | 名称 | 回合 | 天气 | 先手 | 空袭 | 在场单位（德/苏） | 增援 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 2.1 | Fritz on the Don / 弗里茨在顿河 | 1–14 | 晴 | 苏军 | 0 | 68（36/32） | 36 批 94 个单位 |
| 2.2 | Fritz On The Mius / 弗里茨在米乌斯河 | 1–4 | 晴 | 苏军 | 0 | 68（36/32，沿用 2.1） | 第 2–3 回合共 12 批 |
| 2.3 | Fritz Grabs Rostov / 弗里茨夺取罗斯托夫 | 7–14 | 泥泞 | 德军 | 德军 3 | 122（61/61） | 第 7/9/10 回合共 12 批 |
| 2.4 | Soviet Counterpunch / 苏军反击 | 11–14 | 严寒 | 苏军 | 苏军 1 | 141（64/77） | 无 |

2.3/2.4 的在场数含 3 个 Dead Pile 装甲营（`hex` 为空），它们在 `_reset_to_scenario` 里记成 off-map 损失，给德军扣 3 VP——这就是印刷的「Dead Pile (Armor Bns only for VP purposes)」。

## 继承关系

源库里 2.2 的 setup 与 reinforcements 是空的，正文写「Use the Set Ups and Reinforcements in Scenario 2.1」；2.3/2.4 的胜利条件写「Same as Scenario 2.1」。生成器的处理：

- **2.2** 复制 2.1 的初设；增援只保留 `firstTurn ≤ turn ≤ lastTurn` 的批次（第 2、3 回合）。
- **2.3** 复制 2.1 的增援但只保留第 7 回合及以后；同时把已经印在 2.3 初设里的计数器剔掉（第 7 回合的 62/64 骑兵师就在初设里），保证同一个算子不会到场两次。生成器与 `place_due_reinforcements` 各查一次重号。
- **2.3/2.4** 的 `victory` 直接展开 2.1 的 locations 与 thresholds（不做运行时 `ref` 解析，JSON 自包含）。
- **2.2** 有独立胜利条件：7 处目标各 1 VP，其中「进入罗斯托夫」只按进入给分；阈值两档（≤4 苏军胜利，≥5 德军胜利）。

## 入场区

`data/works/rostov/entry_areas.json` 直接取 `map.json` 的 `entry_letter`（13 枚印刷标定），字母所在格就是入场格；同字母多枚圆标取并集，不再向外扩邻域：

| 区 | 方 | 格数 | 入场格 |
| --- | --- | --- | --- |
| A | 德军 | 1 | 1.06 |
| B | 德军 | 1 | 1.23 |
| C | 德军 | 1 | 1.28 |
| D | 苏军 | 1 | 12.35 |
| E | 苏军 | 1 | 21.35 |
| F | 苏军 | 3 | 30.35 / 37.35 / 48.35 |
| G | 苏军 | 2 | 59.30 / 62.20 |
| H | 苏军 | 3 | 47.01 / 54.01 / 62.05 |

通规 5.0 是“放进指定入场区域内的六角格”；5.0c 的沿地图边缘 10 格 / 内陆 5 格外溢只在全部入场格被封锁时才触发，由内核处理，不能把邻域预先并进入场区。否则非入场格会开入场窗，也会错误获得“入场格免炮击/空袭”的保护。

## 增援到场

`GameState.place_due_reinforcements(side)` 在增援阶段开头执行：

1. 取 `turn ≤ 当前回合` 且属于该方的批次；
2. 逐个单位找格：只在剧本声明的入场区里挑，优先当前堆叠最少的格，跳过敌军占格、超过堆叠上限、地形不可进入的格；
3. 整个区都放不下就退回 `_find_entry_hex()`（补给源近似），再不行就留在 `pending_reinforcements`，下一回合重试并写日志；
4. 放下的单位置 `moved=false / attacked=false`，并把该格控制权归该方（与初设一致）。

增援阶段因此没有玩家操作，`_auto_skip_reinforcement()` 在放完后直接进下一阶段；到场记录写在日志（如 `T2 德军 增援到场：1 Geb Mtn Div（4 个单位）`）。

## 骰点与种子

- 所有骰子都走 `GameState.roll_d6()` / `roll_2d6()`（2d6 = 两次独立 d6），炮击、空袭、重建、战斗共用一套。
- `load_work(work, scenario, seed)`：`seed = 0`（默认）每局 `rng.randomize()`，`seed_value` 记下实际种子；非 0 则复现该骰序，供复盘、联机校验与训练环境注入。
- `tests/test_dice.gd` 各取 6 万次：d6 六面卡方 2.75、最大偏差 0.21%；2d6 卡方 9.98（df=10），均值 6.9986，7 最多、2/12 最少。

## 再生成

```powershell
python E:\Project_SCS\SCS\tools\build_scenarios.py
```

脚本会重写 `scenario_2_1..2_4.json`、`entry_areas.json`、`work.json` 的 `scenarios` 列表与 `data/catalog/works.json` 的菜单镜像，并打印每本的在场/增援统计与缺失格、缺失计数器告警。

## 实现状态与已知缺口

- 2.2 的「苏军在西 Krinka/Mius 河以西每单位 −1 VP」已实现（平扣 1，见 `test_rostov_special` R7）。
- 2.1/2.3/2.4 的同类扣分已实现（按有补给的苏军逐支扣 1）。
- 2.1/2.2 开局为晴；2.3 从第 7 回合开局，Turn Record Chart 第 7 格印的是 Mud；第 4/8/11 回合按印刷回合记录条的括号值掷天气（已接）；2.4 为自动严寒。
- 入场区已按印图字母锚点收成 13 个入场格（A/B/C/D/E 各 1，F 3，G 2，H 3），不再使用 2 格邻域；5.0c 的封锁外溢由内核按 10 格/5 格判定。
