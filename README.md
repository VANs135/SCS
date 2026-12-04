# SCS: Rostov '41（Godot 4.7 / Android 横屏）

SCS 1.8 通规内核 + 《Rostov '41》专规的第一个可运行切片。工程只覆盖 **剧本 2.4《Soviet Counterpunch / 苏军反击》**（第 11–14 回合，自动严寒，苏军先手，1 空袭，无增援）。

![896×414 实机比例首屏](docs/screenshot-896x414.png)

## 运行

- Godot 4.7.2（GL Compatibility）。
- 编辑器打开 `E:\Project_SCS\SCS`，运行主场景 `main.tscn`。
- 命令行：`E:\godot\Godot_v4.7.2-stable_win64.exe --path E:\Project_SCS\SCS`
- 设计分辨率 896×414，Android 横屏；桌面窗口默认 2 倍。

## 操作

- 点六角格选单位；同一格重复点可在堆叠内切换单位。
- 按钮由当前阶段和选中单位动态启用：**炮击 / 移动 / 战斗 / 突击 / 空袭 / 结束阶段**。
- 点行动按钮后，盘面高亮合法目标；点目标结算。
- 拖动平移；滚轮缩放；Android 用右上角 `+ / −`。
- 战斗、炮击结果以弹窗显示，战报保留在右侧面板。

## 分层

```
scripts/core/hexgrid.gd      # 平顶 odd-q 几何，格号/邻格/距离/环
scripts/core/game_state.gd   # SCS 1.8：回合/阶段/ZOC/移动/堆叠/突袭/战斗/损失/撤退/推进/进击/补给/格控/VP
scripts/works/rostov/profile.gd  # 罗斯托夫专规：堆叠、天气、空袭值、补给源边缘
scripts/works/rostov/tables.gd   # 作品表格接口：TEC 移动、战斗左移、炮击地形修正
scripts/ui/board.gd          # 盘面绘制、缩放/平移、命中测试
scripts/ui/action_panel.gd   # 行动面板、战报、按钮门禁
scripts/app.gd               # 外壳：数据加载、装配、行动流
```

数据分三层：

- `data/series/scs-1.8.json`：只放通规常量（ZOC +2MP、突袭 2MP、标准取整、结果种类）。
- `data/works/rostov/`：单位、地图、TEC、CRT、剧本、作品元数据。**表格归作品**，core 不写列名/地形名/表值。
- 源数据库：`E:\Project_SCS\Rostov_41\数据库`；导入脚本 `tools/import_ros.py`。

## 已实现

- 回合/玩家回合/阶段顺序（德军多一个前置炮击阶段；苏军只有公共炮击阶段）。
- ZOC：攻击力≥1 且非 DG/OOS；进入 EZOC +2MP；EZOC 阻断补给；撤退进 EZOC 损失 1 步。
- 移动：TEC 地形、河流格边、严寒跨大河 +2MP、EZOC +2MP、3.1e 至少走一格。
- 堆叠 3；超堆叠整堆 DG。
- 战斗：2d6 CRT、标准取整攻防比、地形左移、河流攻方减半、先结算防御方、A/D/r 结果、步损分配、撤退、战后推进。
- 突袭：Open 格、2MP、阶段开始不在 EZOC、阶段内目标限一次、结算后移动结束。
- 炮击：炮兵射程/观察员、每炮每回合一次、每目标每阶段最多 3 次、城市 +1、DG/减损、最后一步不被炮击消灭。
- 空袭：苏军仅公共炮击阶段，1 次；目标 3 格内有友军。
- 专规：严寒（大河可跨、沼泽 2MP、德军装甲攻防减半、德军炮击上限掷骰/2 向上取整）、DG/OOS 效果、补给源边缘、VP 地点与德军损失扣分。
- 罗斯托夫 2.4 初设 138 个在场单位 + 3 个 Dead Pile 装甲营（计入 VP 损失）。

## v0 明确限制

- **地形为自动识别 `terrain_source: auto-v0`**：按地图调色板 + 城市填充/暗像素比例分类；河流格边按蓝色线采样并做双边对称。未做人工逐格校对。
- **地图纹理运行时降采样**：源图 5610×3630 超过部分 Android GLES 设备 4096 上限；启动时按最长边 4096 重采样，仍按原始地图坐标绘制。
- **道路/铁路未进入移动算法**：TEC 的道路/铁路 1/4、1/2 MP 尚未落地；移动只算地形 + 河流 + EZOC。
- **补给源是入口区近似**：德军西/西北边缘、苏军东/南边缘，不是印刷 Entry Area A–H 的精确格。
- **空袭值按 4 处理**（ROS 空中打击标记的印刷值待从算子确认）。
- **VP**：Rostov 采用“进入 3 + 控制 15 / 仅进入 5”的拆分；苏军在西 Krinka/Mius 河以西的扣分未实现；多格地点“同时控制”按“曾经全部进入”近似。
- **减损背面图缺 115 张**：当前回退正面图，盘面用左上角红点标记减损；后续补图或统一做减损滤镜。
- **战斗/炮击提交**：规则要求先声明全部炮击再掷骰；v0 逐次结算。
- **突袭/战斗的堆叠选择**：v0 自动用相邻全部可攻击单位；堆叠内单位不能分别攻击不同目标。
- 未做增援、重建、空军中断、多剧本选择；2.4 本身无增援。

## 数据再生成

```powershell
python E:\Project_SCS\SCS\tools\import_ros.py
```

脚本会重建 `data/works/rostov/*.json`、复制地图和 209 张算子图。地形 pass 约几十秒。

## 测试

```powershell
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_core.gd
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_play.gd
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_turn.gd
E:\godot\Godot_v4.7.2-stable_win64_console.exe --headless --path E:\Project_SCS\SCS --script res://tests/test_rules.gd
```
