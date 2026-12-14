# 待办事项：四作 UI 正确性与玩家隔离（已关闭）

- 日期：2026-12-13
- 范围：AFB、FJ、INS、罗斯托夫四作的专规窗口、血量/减损显示、PVE 与联机前的双方 UI 隔离。
- 结论：原列 5 项（UI-ISO-1、UI-ISO-2、UI-PVE-1、UI-VIS-1、UI-BLOOD-1）已全部落地。前四项已补代码、文档或回归；UI-BLOOD-1 按“背面图 + 红点、不加显式步数点”的口径关闭。

## 1. UI-ISO-1 本机固定席位（已完成）

**实现**

- `scripts/app.gd` 增加 `var local_side := ""`。
  - 空值：SOLO 与同机 PVP/热座沿用 `active_side`。
  - 非空：本机固定执这一席，不随行动方切视角。
- `_viewer_side()`：PVE 返回 `player_side`；有 `local_side` 返回它；否则返回 `active_side`。
- `_is_human_side(side)`：PVE 只看 `player_side`；有 `local_side` 只看本机席；否则 SOLO/热座两边都算。
- `scripts/ui/home.gd` 增加 `fixed_local_side`。只有房间 `guest_kind` 为 `remote`/`net` 时才把房主席位写进 `app.local_side`；同机 PVP 保持空值，热座行为不变。回菜单清空。
- `scripts/net/lobby.gd` 的 `guest_label()` 支持 `remote`/`net` → “远端玩家”，`mode()` 仍归 PVP。

**验证**

- `tests/test_ui_side_isolation.gd`：11 项 PASS。
  - SOLO 跟随 `active_side`；同机 PVP 两边可见。
  - `local_side=axis` 时苏军行动仍看德军，且看不到苏军。
  - PVE 下 `local_side` 不覆盖玩家席。

## 2. UI-ISO-2 私有窗口归属收口（已完成）

**实现**

- `scripts/app.gd` 增加统一门禁 `_side_can_see(side)`：
  - `side` 为空 → `false`，新增窗口不声明归属侧时默认不显示。
  - 非空 → 只调 `_is_human_side(side)`，不再各窗口另写 `_is_pve()` 分支。
- 已收口：
  - `_refresh_air_split_window()`：不可见侧不再一律自动 `declare_air_split(side,0)`；只有 PVE 的 AI 侧自动归零，联机对手侧只隐藏。
  - `_refresh_dz_window()`：`state.dz_side` 不归本机则整窗隐藏。
  - `_refresh_air_window()`：防空窗 `visible = _side_can_see(_air_aa_hold_side)`；只有 PVE 且非本机侧才 `_queue_ai_aa_answer()`；空袭/空降名册对非本机侧隐藏。
  - `_refresh_repl_window()`：非本机侧隐藏；只有 PVE 才替 AI 执行 `apply_replacements`，联机对手侧不代结算。
  - `_refresh_reinf_window()`：当前行动方不归本机则隐藏。
  - `_open_step_loss_choice()`：非本机侧，PVE 交给 AI 选损；非 PVE 直接返回，不代对方选。
- 联机传输层尚未接入；当前 `LobbyRoom` 只有 `ai`/`local` 补位，`remote`/`net` 是预留钩子。

**验证**

- `tests/test_ui_side_isolation.gd` 覆盖 `_side_can_see("") == false`、PVE AI 私有窗口、联机席位不可见对手侧。

## 3. UI-PVE-1 AI 多候选减损（已完成）

**实现**

- `scripts/ai/simple_ai.gd` 新增 `choose_step_loss(candidates) -> String`。
  - 排序：已减损优先 → 低防御 → 低攻击 → 低移动；同值按候选原序，保证可重复。
- `scripts/app.gd` 新增 `_ai_step_loss_pick(cands)`：优先调 AI 策略，无 AI 时兜底候选第一枚。
- `_open_step_loss_choice()` 的 PVE 非本机侧改用该策略；SOLO 仍打开选择窗由玩家点选。

**验证**

- `tests/test_ai_step_loss.gd`：8 项 PASS。
  - PVE AI 侧多候选不打开 `choice_card`；减损落在预期单位；已减损单位优先；SOLO 仍打开选择窗。

## 4. UI-VIS-1 四作窗口目检与触摸回归（已完成）

**截图**

- 每作至少一张 1280×720 阶段窗口图，存在 `_工作文件/verify_*.png`（工作产物，不入提交）：
  - AFB 5.0 初设：单位绿框、已调计数、确认初设。
  - FJ 5.1 空降：空降窗常开、无空降名册/关闭按钮、Ju-52 余量、落点高亮。
  - INS 5.4：3.2 爆破判定窗，只有爆破/不爆破两键，无格号输入。
  - 罗斯托夫 2.4：炮击阶段、堆叠窗“上限 3 / 已选 3 / 战力 3”。

**盘面入口审计**

- 代码内没有让玩家输入格号的 `LineEdit`/`TextEdit`；唯一 `LineEdit` 是存档命名 `scripts/ui/home.gd:853`。
- 需要选格/选堆叠的窗口均只发“去盘面点”的提示，不放格号按钮：
  - `scripts/app.gd:2098`（待选格已在盘面高亮，窗口不再列格号按钮）
  - `scripts/app.gd:2199`（目标格/散射格只从盘面点）
  - `scripts/works/fj/profile.gd:1141`（架桥不在菜单里列格号）

**触摸回归**

- 新增 `tests/test_board_touch.gd`：7 项 PASS。
  - 长按 0.75s 弹出右键菜单，抬手不补一次左键。
  - 初设双击开堆叠：第一下仍是普通点击，第二下 `hex_double_clicked`。
  - 双指分开拖动放大，不误触平移。

## 5. UI-BLOOD-1 步数显示口径（已关闭）

**口径**

- 两血单位掉步：有 `back_image` 就换背面算子图（印值取背面），并保留盘面左上角红点作状态提示。
- 不增加显式“2/1”步数点或数字 pip：算子背面已印新数值，再加点会重复。
- 一步单位仍按“掉一步即消灭”，库内不登记背面图。

**实现位置**

- `scripts/ui/board.gd:699` `_unit_texture()`：`step_loss`/`face_back` 时优先背面图。
- `scripts/ui/board.gd:1139`：减损单位画红点；注释同步“背面缺失时红点仍能标出减损”。
- 罗斯托夫两步单位背面数值已在 `test_rostov_back_values.gd` 核对（C003 正面 `3-5-6`，减损 `2-4-6`）。

## 6. 回归清单

本轮改动后统一重跑并通过：

- `test_ui_side_isolation.gd`
- `test_ai_step_loss.gd`
- `test_ui_smoke.gd`
- `test_ui_entry_pick.gd`
- `test_fj_pve.gd`
- `test_fj_air_window.gd`
- `test_ui_dz_choice.gd`
- `test_afb_work.gd`
- `test_fj_work.gd`
- `test_board_touch.gd`

此前已通过、规则层未再改动的：

- `test_rostov_back_values.gd`
- `test_rostov_special.gd`
- `test_steps.gd`
- `test_ins_back_values.gd`
- `test_ins_airdrop.gd`

## 7. 后续（不属于本轮待办）

- 联机传输层与真实远端房间 UI 尚未接入；`local_side` 与 `fixed_local_side` 只留了入口。
- 新增私有窗口仍靠 `_side_can_see()` 约定；若要框架级硬门禁，可在窗口注册表里要求显式 owner。
- 真实安卓触摸设备的长按/双击/双指手感和 PC 等价性仍需真机抽验；本轮用同一 `_gui_input` 路径做了 headless 回归。

## 8. 提交边界

- 已提交：`scripts/app.gd`、`scripts/ai/simple_ai.gd`、`scripts/ui/home.gd`、`scripts/net/lobby.gd`、`scripts/ui/board.gd`（仅注释）、`tests/test_ui_side_isolation.gd`、`tests/test_ai_step_loss.gd`、`tests/test_board_touch.gd`、本文件。
- 不提交：`addons/godot_ai` 的本地改动、`_工作文件` 下的截图与探针、Godot 生成的 `*.gd.uid`。
