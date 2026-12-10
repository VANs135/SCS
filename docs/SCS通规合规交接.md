# SCS 1.8 通规程序合规交接

## 第二轮复核记录

- **通规 9.0b、9.0d、9.1**。撤退每走一步就处理该步产生的折损，并在拥有者确认前暂停。同一堆叠同一步进入同一敌军控制区格只损一点。单位在途中被消灭时，后续格不会再改变控制权。减损翻面使原先选定的后续路线失效时，幸存单位从暂停格重新选路。执行与恢复在 `GameState._continue_retreat()` 和 `resume_retreat()`。
- **INS 3.2**。常规移动或进击的可达路径在首次进入待炸桥端时止步，桥端可落位并立即触发德军决定。普通移动在决断后可使用剩余移动力。战后推进暂停在触发格，决断后按当前桥况校验并继续已选路径。爆破成功会截断已选的跨桥步骤。
- **INS 5.11**。印刷坐标 E36.17 对应地图 `E_Bot.36.17`。每回合的补给 VP 由 `InsProfile.on_player_turn_end()` 在双方完成行动时检查 E36.17 至 C31.09 的路线。第 3 回合起记账。旧存档中已经结束的回合沿用原账本，本回合在结束时按当前盘面结算。

### INS 剧本补给源

| 剧本 | 盟军补给源 | 德军补给源 |
| --- | --- | --- |
| 5.1–5.4、5.12 | 依 1.8a。XXX Corps 追溯至入场区 A，空降部队按师追溯 | 依 1.8a |
| 5.5 | 空降部队断补，XXX Corps 追溯至 A42.14 | A44.18、A51.13、A49.08 |
| 5.6 | A46.15 | A54.10、A54.07、A54.03、A51.03 |
| 5.7 | 战场南缘，空降部队与 XXX Corps 各按各自规则追溯 | 战场北缘 |
| 5.8 | C1.13 | 入场区 C、D，以及 C18.01、C22.01 |
| 5.9 | 空降部队依 1.8a，XXX Corps 追溯至 A34.xx 沿线道路格 | 依 1.8a |
| 5.10 | 空降部队依 1.8a，XXX Corps 追溯至 C48.07 | 依 1.8a |
| 5.11 | 空降部队依 1.8a，XXX Corps 追溯至 E36.17 | 依 1.8a |

第二轮回归用例覆盖 `tests/test_retreat_stack_loss.gd` 的逐格折损与继续撤退、`tests/test_ins_bridges.gd` 的桥端暂停与爆破后路线校验、`tests/test_ins_victory.gd` 的回合末计分，以及 `tests/test_ins_data.gd` 和 `tests/test_ins_supply_route.gd` 的剧本补给源与实际断补判定。

第二轮非 AI 全量回归为 `PASS=2906 FAIL=0 ERR=0`，汇总在 `_工作文件/r100_final/all_no_ai.log`。界面探针验证了 EZOC 折损时暂停和德军决断后继续移动。层界、母版纪律和通规溯源门禁均通过。

## 第一轮复核记录

- 通规 8.0a–c 的候选由 `loss_candidates()` 按本场已分配点数和当前剩余军力给出。并列最强者由拥有者选首损，已减损单位仍参与本场的首轮分配。
- 按通规 9.0b、9.0d 和 9.1，撤退窗逐格选路径。走入敌军控制区或受阻时，受影响的单位由拥有者分配折损。9.2 少退一格的战损会在进入撤退前指派。
- 通规 3.3b 的单枚和整堆移动均核对行动方与阶段。10.0 的推进每格检查通行、堆叠和作品限制，多格另查进击资格。12.1a 的补给线与撤退共用道路通行判定。
- 罗斯托夫原文 `_工作文件/rules/rostov.txt` 第 8 页 TEC 的 P 图例规定，被迫穿越禁入**格边**须消灭单位。下文 §4 的旧判断只核对了未带图例的 JSON。通规内核处理未完成撤退格数的折损，两套作品各自执行本作的 TEC。
- 按罗斯托夫 1.6e 和 INS 1.10/1.11，炮击界面可把空袭一并声明，并按选择顺序结算。罗斯托夫的空袭减损由射击方指定。
- INS 多地形炮击按 1.3a 保留树林负修正。断补炮兵按 1.8a 只在实际耗用有限库存时开火。全格桥按 1.13 在移动中也只容一枚，渡口按 1.14 仅在常规移动开放。装甲按 1.16 可沿轻桥攻击，移动和推进仍受桥型与 2.3 的配属距离限制。
- INS 5.8 在第 10 回合只进行德军的玩家回合，随后恢复盟军先手。乌登的终局补给与连续四回合阻断按剧本补给源和回合末记录判定。
- 第一轮非 AI 全量回归为 `PASS=2870 FAIL=0 ERR=0`。两格撤退路径和炮击合并空袭的界面探针通过，层界、母版纪律、通规溯源门禁通过。

以下保留原交接记录，§4 的描述对应交接时的代码状态。

- 交接日期：2026-12-10
- 工程仓库：`E:\Project_SCS\SCS`
- 分支：`main`
- 当前 HEAD：`2b8b0be 6.0b：单个目标突袭由玩家选择出击单位`
- 引擎：Godot 4.7.2 控制台版
- 规则原文：`_工作文件\rules\scs18.txt`
- 当前状态：工作区干净；本轮提交均未推送

## 1. 这轮工作的目标与口径

这轮不是做新功能，而是把 SCS 1.8 通规逐条落到程序里，并清理“规则没写、程序自己替玩家决定”的地方。

固定口径：

1. 规则没写的不能无中生有，不能编造。
2. 需要玩家选择的，程序不能自动结算，也不能给自动兜底。
3. 不需要玩家选择的，才允许程序按规则自动结算。
4. 通规判断优先放在 `GameState` 内核；作品差异才下沉到 `work_profile`，不要为通规临时加作品开关。
5. 所有规则结论以 `scs18.txt` 原文为准；作品 TEC 只处理该作品明确写出的差异。

## 2. 当前已完成状态

- 8.0c 损失未派满不能确认。
- 9.0b/9.0d 撤退折损由玩家指定承担单位。
- 9.0b 部分撤退必须选落点，并按未走满格数折算损失。
- 9.1c 补给源方向已进入撤退落点过滤。
- 7.2e 炮兵不能参战、不能随推进；0 印刷攻击力单位不能单独进攻。
- 混编堆叠突袭时，只有能突袭的单位参战；不能突袭的单位留在发起格。
- 单个守军目标突袭时，由玩家在候选单位中指定出击单位。
- 全量非 AI 回归：`PASS=2824 FAIL=0 ERR=0`。

## 3. 已提交改动

| 提交 | 内容 |
| --- | --- |
| `8d2fb12` | 8.0c 损失未派满不能确认；9.0b/9.0d 撤退折损与部分落点；9.1c 补给方向；炮兵推进限制 |
| `c64e162` | 7.2e 内核禁止 0 印刷攻击力单位单独进攻 |
| `1d189e8` | 7.2e 炮兵不能参战、不能随推进；移除按作品开关 |
| `3210d35` | 6.0b/7.2e 混编突袭只带能突袭单位，不能突袭的留在发起格 |
| `2b8b0be` | 6.0b 单个目标突袭由玩家选择出击单位 |

### 3.1 混编突袭的最终口径

用户明确口径：**“堆叠混编无法突袭的单位去进攻，那么无法突袭的单位会被放下在发起突袭的格子。”**

当前实现：

- `overrun_attackers()` 只返回真正能参战的单位。
- 炮兵、当前不能攻击、进击阶段没有进击资格、付不起这次突袭花费的单位，留在发起格。
- 留下的单位不付突袭 MP、不随推进、不写入 `overrun_stacks`。
- 6.1b 只锁实际参战的堆叠，不把同格静止友军一起锁死。
- 目标格只有单个守军时仍按 6.0b 只出一枚；目标格是堆叠时才整叠突袭。

### 3.2 单目标突袭的玩家选择

`scripts/core/game_state.gd`：

- `overrun_single_candidates()`：枚举发起格中所有对该单个目标有突袭资格的单位。
- 候选逐枚调用 `overrun_targets_for()`，因此已经受 6.0b、6.1b、7.2e、MP 和作品攻击限制过滤。

`scripts/app.gd`：

- `_resolve_overrun_target()`：目标只有单个守军且候选多于 1 时，打开“选择突袭单位”窗；只有 1 个候选时直接执行。
- `_open_overrun_pick()` / `_commit_overrun_pick()`：未点选前“突袭”按钮禁用；点选后才允许确认。
- 目标格是堆叠时不弹这个窗，仍按整堆突袭。
- 选择窗打开时点盘面只提示“先在左侧选择执行突袭的单位”，不会误结算。

## 4. 仍未关闭的通规审计项

以下问题已核实代码位置和规则冲突，但尚未修改。行号会随提交漂移，定位以函数名为准。

### P1：8.0b 损失顺序仍会绕过“每人先各一点”

- 位置：`scripts/core/game_state.gd` 的 `_loss_on()`，当前约 `4071` 行。
- 现状：`fresh` 只在进入循环前计算一次，且只包含“尚未减损”的单位。若最强单位是满编、较弱单位已预先减损，第一点给最强，第二点仍会落在 `fresh` 里的最强单位，较弱单位这一场一点都没吃。
- 规则：8.0a 第一点由最强承担；8.0b 所有人各承担一点后，才允许第二点；8.0c 其余由拥有者自由分配。
- 待改：每轮应用损失后重新计算“本场尚未承担过损失”的集合，不能在循环外固定 `fresh`；同时保留 8.0a 的最强优先。

### P1：8.0c 重复点选被去重，玩家自由分配没有真正落地

- 位置：`_loss_on()` 的 `chosen` 处理，当前约 `4086-4088` 行；UI 写入在 `scripts/app.gd` 的 `_commit_choice()` 损失名单分支。
- 现状：UI 允许玩家重复点同一单位，把次数放进 `loss_units`；内核用 `not order.has(uid)` 去重，第二点及以后被丢掉。
- 规则：8.0c 其余损失由拥有者自由分配，可以集中到同一单位，只要不超出其承受能力。
- 待改：`chosen` 要保留重复次数，或在 UI 侧改成“点数计数器”；内核不能把重复指定直接丢弃。

### P1：8.0a 并列最强时，内核和 UI 口径不一致

- 位置：`_loss_on()` 的 `strongest` 选择，当前约 `4081-4085` 行；UI 的 `_assign_loss()` 在 `scripts/app.gd` 约 `6104` 行。
- 现状：内核固定取遍历到的第一个最强单位；UI 允许玩家在并列者中选谁吃第一点。
- 规则：8.0a 只规定“最强单位承担第一点”，并列时谁承担需要统一口径。
- 待确认：是允许玩家在并列者中选，还是按固定顺序自动取第一枚。确认后再统一内核和 UI。

### P1：10.0 多格推进漏查进击资格和作品移动限制

- 位置：`advance_after_combat()` 当前约 `4525` 行，多格推进判断约在 `4540` 附近；`_advance_ok()` 当前约 `4620` 行。
- 现状：
  - 多格推进只检查 `unit_def(uid).get("exploit")`，没有检查 `cannot_exploit(uid)`。
  - 没有检查 `profile.exploitation_allowed()`。
  - 第一格进入目标格时查了 `profile.move_block_reason()`；第二格起 `_advance_ok()` 只查地形、敌军、堆叠，没查作品移动限制。
- 规则：10.0 只有 Exploit 单位可超过一格；推进后必须满足堆叠；作品层移动限制在多格推进中同样有效。
- 风险：INS 2.3 的装甲营“不得离开空降师 10 格”可在多格推进时被绕过。

### P1：9.0b 撤退“可进入”用了原始地形，没吃道路

- 位置：`retreat_next_hexes()` 当前约 `4308` 行；`retreat_destinations()` 当前约 `4338` 行；已有道路判定 `can_enter_for_zoc()` 当前约 `2986` 行。
- 现状：撤退用 `terrain_mp_for()` + `edge_cost()` 判断，未使用已经处理 3.2b 道路抵消的 `can_enter_for_zoc()`。
- 规则：9.0b 的撤退格必须按正常移动可进入来判断；穿过沼泽/禁入地形的道路，正常移动能进，撤退也应能进。
- 风险：把本可沿道路撤退的路径误判为“不能进”，多记 9.0b 损失。

### P1：9.0b 的“强制消灭”被泛化到了所有作品

- 位置：`_forced_through_prohibited()` 当前约 `4404` 行；消灭分支在 `_retreat_one()` 当前约 `4428` 行。
- 现状：只要更远一格全是禁入格边，就直接 `eliminate_unit()`，对罗斯托夫也生效。
- 规则：`Destroy any unit forced into this terrain in a hex without a road` 只写在 INS 的 TEC 图例里（`data/works/ins/tec.json:30-31`）；罗斯托夫 TEC 没有这句。
- 罗斯托夫应按通规 9.0b：每有一个不能完成的撤退格数，整堆损一点，不是消灭。
- 待改：把“强制消灭”收进 INS 作品层，或由作品 TEC 标志控制；基类只做通规的逐格折损。

### P1：9.1a/9.1d 撤退路径仍由程序评分选择

- 位置：`_retreat_one()` 当前约 `4428` 行；UI 最终落点选择在 `scripts/app.gd` 的 `_open_retreat()` 当前约 `6500` 行。
- 现状：UI 只让玩家选最终落点；`_retreat_one()` 仍按“离战斗格更远 + 靠近补给源 + 避开 EZOC”的评分自动走每一步，`dest` 只是偏置，不是玩家指定的逐格路径。
- 规则：9.1a 由拥有者玩家为自己的单位选择撤退路径；9.1d 的避开 EZOC 也是玩家选择权。
- 待确认：是要求每一步都由玩家点选，还是只选最终落点即可。当前实现属于“只选最终落点”，但路径仍自动生成，和 9.1a 的字面仍有距离。

### P2：3.3b 移动内核没有校验侧别和阶段

- 位置：`move_unit()` 当前约 `3306` 行；`_walk_field()` 在其附近。
- 现状：UI 有过滤，但内核直接调用可以移动敌方单位；没有统一校验 `unit_side(uid) == active_side` 和当前阶段。
- 规则：3.3b 约束应落在内核，不能只靠 UI 过滤。
- 待改：`move_unit()` 入口统一拒绝非当前行动方、非移动/进击/道路行军阶段，以及已结束移动的单位。

### P2：12.1a 补给线判定仍用原始地形

- 位置：`supply_map()` 当前约 `4890` 行，地形判断约在 `4874` 附近（旧行号）。
- 现状：判断补给线可通时用 `terrain_mp()` 原始地形，和 9.0b 的道路问题同源。
- 规则：补给线沿道路/可通行地形时，应按实际可通行判定，不应因为原始地形是沼泽/禁入就截断。
- 待改：补给线搜索复用 `can_enter_for_zoc()` 或抽出的共同可进入判定，避免与移动、撤退各写一套。

## 5. 关键代码地图

`scripts/core/game_state.gd`：

| 函数 | 大概行 | 用途 |
| --- | --- | --- |
| `can_enter_for_zoc()` | `2986` | 已处理道路抵消的可进入判定；撤退/补给应复用 |
| `move_unit()` | `3306` | 移动入口；目前缺侧别/阶段内核校验 |
| `overrun_stack_key()` | `3663` | 可传实际参战名单，用于 6.1b 标记 |
| `overrun_single_candidates()` | `3752` | 单目标突袭候选 |
| `overrun_targets_for()` | `3762` | 突袭目标与 6.1b 过滤 |
| `_loss_on()` | `4071` | 8.0a/b/c 损失分配；仍有 `fresh` 和重复指定问题 |
| `retreat_next_hexes()` | `4308` | 9.0b 撤退可进入邻格 |
| `retreat_destinations()` | `4338` | 9.0b 多步撤退落点 |
| `_forced_through_prohibited()` | `4404` | 强制消灭；应只属于 INS |
| `_retreat_one()` | `4428` | 自动评分走撤退路径 |
| `advance_after_combat()` | `4525` | 10.0 推进；多格资格有缺口 |
| `_advance_ok()` | `4620` | 推进落点校验；缺作品移动限制 |
| `supply_map()` | `4890` | 补给线；仍用原始地形 |

`scripts/app.gd`：

| 函数 | 大概行 | 用途 |
| --- | --- | --- |
| `_stack_attackers()` | `4351` | 7.2e 战斗参战名单（炮兵剔除、至少一枚非 0） |
| `_resolve_overrun_target()` | `4922` | 单目标突袭分流到玩家选择窗 |
| `_open_overrun_pick()` | `4938` | 突袭候选窗 |
| `_commit_overrun_pick()` | `5014` | 确认玩家选中的突袭单位 |
| `_open_retreat_loss()` | `5890` | 9.0b/9.0d 撤退折损指定窗 |
| `_assign_loss()` | `6104` | 8.0c 损失分配 |
| `_open_retreat()` | `6500` | 9.1a 最终落点选择 |
| `_commit_choice()` | `6972` | 战果选择提交；损失重复指定在这里写入 |

## 6. 规则原文锚点

都在 `_工作文件\rules\scs18.txt`：

- 6.0 / 6.0b / 6.0c：突袭成本、单个目标只出一枚、目标地形花费上限。
- 6.1a / 6.1b：进击阶段突袭资格、一个进攻堆叠一阶段一次、一个目标一阶段一次。
- 6.2a：突袭后必须进入空出的目标格，常规移动结束。
- 7.2e：0 印刷攻击力单位可跟随非 0 单位参战、分摊损失、推进；没有印刷攻击力的单位不能参战。
- 8.0a / 8.0b / 8.0c：第一点最强；所有人各一点后才第二点；其余由拥有者自由分配，且只限实际参战单位。
- 9.0b / 9.0d：撤退折损整堆每格 1 点，由拥有者指定承担单位；进入 EZOC 再损 1 点。
- 9.1a / 9.1b / 9.1c / 9.1d：玩家选撤退路径；每步离初始格更远；尽量靠近补给源；可为避 EZOC 违背。
- 10.0：防御方原格是推进第一步；进入后可到任意位置；仅 Exploit 可超过一格；推进后满足堆叠。

作品差异：

- INS TEC：`data/works/ins/tec.json:30-31`，禁入地形无道路时强制消灭。
- 罗斯托夫 TEC：没有这句，不能按 INS 处理。

## 7. 复现与验证

全量非 AI 回归：

```powershell
cd E:\Project_SCS\SCS
pwsh -File _工作文件\run_all_no_ai.ps1
Get-Content _工作文件\r99_all_tests.log -Tail 6
```

当前基线：

```text
TOTAL  PASS=2824  FAIL=0  ERR=0
```

单测重点：

```powershell
& "E:\godot\Godot_v4.7.2-stable_win64_console.exe" --headless --path E:\Project_SCS\SCS --script res://tests/test_overrun_rules.gd
& "E:\godot\Godot_v4.7.2-stable_win64_console.exe" --headless --path E:\Project_SCS\SCS --script res://tests/test_overrun_pick.gd
& "E:\godot\Godot_v4.7.2-stable_win64_console.exe" --headless --path E:\Project_SCS\SCS --script res://tests/test_retreat_stack_loss.gd
& "E:\godot\Godot_v4.7.2-stable_win64_console.exe" --headless --path E:\Project_SCS\SCS --script res://tests/test_combat_choice.gd
```

相关测试文件：

- `tests/test_overrun_rules.gd`：突袭成本、单目标、混编堆叠、炮兵不推进。
- `tests/test_overrun_pick.gd`：单目标多候选时玩家必须点选，未选不能确认。
- `tests/test_retreat_stack_loss.gd`：9.0b/9.0d 撤退折损。
- `tests/test_combat_choice.gd`：8.0c 未派满不能确认、撤退逐枚、推进不自勾。
- `tests/test_zero_attack.gd`：7.2e 0 印刷攻击力。
- `tests/test_split_paths.gd`：撤退分落点、推进分路径。

临时验证脚本：

- `_工作文件\probe_loss.gd`：复现 8.0b 损失顺序问题；未跟踪、未提交，可重跑，但不要误当正式测试。
- 临时脚本一律放 `_工作文件`，不要放工程根目录。

## 8. 工作纪律与用户偏好

- 工程改动只在 `E:\Project_SCS\SCS`；临时文件、探针、截图、日志放 `_工作文件`。
- 不要未经授意运行 `ai-selfplay`；内置 AI 对打单轮 4-5 分钟，全量回归脚本已默认跳过 `test_ai`。
- 通规问题不要新增“按作品开关”来绕过；只有作品 TEC/专规明确写出差异时，才下沉到作品层。
- 规则冲突先读原文，再定位代码；结论要给 `文件:函数` 或 `文件:行` 证据。
- 需要玩家选择的环节，不能保留“确认时自动兜底”；未选满时按钮应禁用或明确阻止。
- 提交前至少跑对应单测和全量非 AI 回归；提交信息写规则条款和口径，不要只写“修 bug”。
- 未经用户明确要求不要推送远端；当前本地 `main` 领先 `origin/main`。

## 9. 建议的下一步顺序

1. **8.0b/8.0c 损失分配**：先修 `fresh` 每轮重算，再修重复指定；这两项直接影响战果结算，优先级最高。
2. **10.0 多格推进**：补 `cannot_exploit()`、`profile.exploitation_allowed()`、`move_block_reason()`，并加 INS 装甲营多格推进回归。
3. **9.0b 道路撤退**：把 `retreat_next_hexes()` / `retreat_destinations()` 改用 `can_enter_for_zoc()`，加“道路穿沼泽可撤退”用例。
4. **9.0b 强制消灭收口**：把 `_forced_through_prohibited()` 的消灭分支移入 INS 作品层；罗斯托夫只按通规折损。
5. **9.1a 逐格路径**：先和用户确认粒度；若要求逐格，UI 需要像撤退折损一样逐枚点选路径，不能再由 `_retreat_one()` 评分。
6. **3.3b 移动内核校验**：`move_unit()` 入口补侧别、阶段、已结束移动校验。
7. **12.1a 补给线地形**：与 9.0b 共用可进入判定，避免道路问题第三次出现。

## 10. 接手后的第一轮检查

```powershell
cd E:\Project_SCS\SCS
git status --short
git log --oneline -5
pwsh -File _工作文件\run_all_no_ai.ps1
```

确认：

- HEAD 是否为 `2b8b0be` 或包含它的后续提交；
- 工作区是否干净；
- 全量回归是否仍为 `FAIL=0 ERR=0`；
- 若继续修 8.0b，先重跑 `_工作文件\probe_loss.gd`，不要直接改 UI 表现。

## 11. 第二轮 review 后的补给修补（2026-12-10）

本轮 review verdict 为 `changes_required`，确认 4 个缺陷，已按清单修复：

1. **5.12 补给规则未就绪**：`supply_rules_ready("allied")` 改认 Entry Area A 的非空 hexes。5.12 只给 `xxx_corps_entry`，没有静态 airdrop/DZ；旧判定返回 `ready=false`，`compute_supply` 整方放行，所有盟军单位永远有补给。回归断言 `5.12 supply rules are ready with Entry Area A` 与远端地面单位 OOS。
2. **XXX 补给跨无桥河流**：`_xxx_supply_edge_blocked` 补 `river && !bridge` 分支，恢复旧道路 BFS 与五格越野 BFS 都有的 12.1a 限制。回归断言 `supply trace refuses an unbridged river`。
3. **友军渡口补给不可通行**：`can_enter_for_zoc` 增加可选 `side_override`；`_bfs_supply` 与 `supply_map` 传入当前补给侧，不再用空 uid 判 1.15b。回归断言友军工兵渡口对 Allied 补给开放、对 German 关闭。
4. **`blocked_supply` 文案反向**：`cut=true` 时改为“补给已被切断”，未切断才说“仍可追溯补给”。

验证：`tests/test_ins_supply_route.gd` 全过；全量非 AI 回归 `_工作文件\r99_all_tests.log` 为 `TOTAL PASS=2914 FAIL=0 ERR=0`（新增 8 条断言）。本轮未运行 `ai-selfplay`，也未提交/推送。

## 12. 空降警戒与入场单位窗（2026-12-10）

- **空降警戒圈**：`GameState.enemy_road_march_warning_hexes(side, radius)` 按 `road_march_enemy_distance()` 生成敌军 `radius` 格内的格集合，忽略地形；`app._airdrop_warn_overlay()` 仅在 `AIR_DROP` 阶段把它压成暗红半透明罩，空降名册同时提示“落此本回合不能道路行军”。只做提示，不改变 `can_drop` / 落点判定。
- **字母入场区不按普通堆叠选（A–L 全部）**：`ROAD_MARCH` 阶段点任一字母入场区（`entry_areas.json` 的 A–L，A 为盟军南缘 `E_Bot.1.13`，B–L 为德军入口）时，`app._select_hex()` 进入 `entry_pick_open`，`selected_units` 默认空；左侧标题改为“入场单位”，玩家可以单选，也可以点第二枚加选成多选，再点一次收回。地图上的普通堆叠窗仍全选，不受影响。`GameState._in_entry_area()` 的 1.12a(c) 豁免仍保留。
- **入场多选是逐枚队列，不是整堆移动**：`GameState.move_stack()` 在 `ROAD_MARCH` 阶段直接拒绝并提示“道路行军必须逐枚离开，不能整堆移动”；`app._walk_to()` 在入场窗多选时只让当前主选那一枚先上路，其余仍留在入场窗里并保持选中，下一击再送下一枚，避免把多选变成同格整堆道路行军。`GameState.move_unit()` 同时拒绝在道路行军阶段进入已有友军的终点，防止逐枚走同一格后仍以堆叠结束；`app._update_action_context()` 也不再把这些已占格铺进绿色道路行军范围。
- 回归：`tests/test_road_march.gd` 新增警戒圈半径断言；`tests/test_ui_entry_pick.gd` 验证 A/C 字母入口默认不选、单选、多选、取消、多选队列逐枚上路（主选先走、余枚仍选中）、第二枚不能在同一目标叠堆、已占格不再出现在绿色范围、普通地图堆叠仍全选且不进 entry 模式。视觉截图 `_工作文件/airdrop_warn.png`、`_工作文件/entry_pick_multi.png`。
