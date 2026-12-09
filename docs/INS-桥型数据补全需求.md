# INS 桥型数据补全需求

2026-12-09 · 工程 `E:\Project_SCS\SCS` · 数据源 `E:\Project_SCS\It_Never_Snows\图片素材\map\_数据库`

状态：实桥部分已实现；**候选桥部分已于 2026-12-09 晚撤销**。桥只有“存在 / 不存在”两种状态，工兵架桥另算；下文涉及 `bridge_candidate` / `bridge_candidates` / 候选层的段落仅作历史记录，不再实施。
范围：INS 地图数据层与场景桥目录，不改通规/专规判定

## 1. 背景

INS 地图数据库在 2026-12-09 已更新，`map_edges_v2.json` 不再只给一个 `bridge=true`，而是已经拆出：

- `bridge_kind`：`normal` / `light`
- 走线：`bridge_route`、`road_class`、`rail_present`
- 限重：`notank`
- 整格桥：`map_hexes.json` 的 `meta.full_bridge_list`、`meta.full_bridge_pontoon`
- 候选桥：`bridge_candidate`

SCS 当前的 `data/works/ins/map.json` 已经在用 `bridge`、`light_bridge`、`road_*`、`railroad` 这些 token，但桥的类型只被隐式表达：普通桥只是一个 `bridge`，轻桥只靠 `light_bridge`，没有 `bridge_kind`、`route`、`notank` 的独立字段；`bridge_candidate` 则完全没有进入 `map.json`。

这导致三个问题：

1. 地图层无法区分“普通公路桥 / 铁路桥 / 限重桥”，只能靠 token 猜。
2. `bridge_candidate` 没有独立层，既不能显示，也不能和已判实桥区分。
3. `bridges.json` 里的 16 座命名桥只有 `fullHex`、`spans`、爆破 roll，没有桥型、走线、限重字段，无法和地图库对齐。

本需求只补数据表达与绑定，不重新识别桥，不把候选桥直接变成可通行桥。

## 2. 目标与非目标

### 2.1 目标

1. 在 `map.json` 中完整保留 `bridge_kind`、`route`、`notank`，并派生出稳定的 `bridge_type`。
2. 保留现有 `hexsides` token 兼容性，现有移动、战斗、补给逻辑不需要因本需求改规则。
3. 为 `bridge_candidate` 建立独立候选层：可查询、可显示，但不可通行、不计入 `bridge_nb`。
4. 把整格桥与浮桥单独标记，避免和普通格边桥混算。
5. 把 `bridges.json` 的 16 座命名桥 + 1 座浮桥补上桥型字段，并绑定地图桥边。
6. 给构建脚本加校验，数据不一致时构建失败，而不是静默丢字段。

### 2.2 非目标

- 不重新做桥的图标识别，不改 `bridge_kind` 的源判定。
- 不把 30 条未决候选桥直接判成实桥。
- 不改轻桥“装甲禁行”规则；该规则已在 `profile.gd` 按 `light_bridge` token 实现。
- 不处理 Ferry、Border 区域填充、城名/VP 绑定、聚落等级 95 格冲突。
- 不改 45 格手工地形修订。
- 不把 Full Hex Bridge 当成普通格边桥重复计数。

## 3. 数据基线

以下数量按 `map_edges_v2.json` 的定向记录去重后的无向边统计，作为本次验收基线：

| 项目 | 数量 | 说明 |
|---|---:|---|
| 可通行桥边 | 198 | `bridge=true`，去重后 |
| 普通桥 `normal` | 181 | 定向 362 |
| 限重桥 `light` | 17 | 定向 34，`notank=1` 与之完全一致 |
| 公路桥 | 168 | primary 39 + secondary 129 |
| 铁路桥 | 30 | normal 29 + light 1 |
| 整格桥 | 7 格 | `full_bridge_list` |
| 其中浮桥 | 1 格 | `A.49.7`，`full_bridge_pontoon` |
| 候选桥记录 | 31 条 | 去重后；其中 1 条与实桥重叠 |
| 未决候选桥 | 30 条 | secondary 18 / primary 9 / rail 3 |
| 场景命名桥 | 16 座 | `bridges.json.catalog` |
| 场景桥跨度 | 21 条 | 21 条均能对上地图桥边 |

注意：`说明.md` 第 116 行仍写“桥 24 / 候选 31 / 合计 55”，是旧口径；本次以 `map_edges_v2.json` 实际数据为准，并同步修正文档表述。

## 4. 桥型定义

桥型由两个正交维度组成，不把整格桥硬塞进格边枚举：

- `bridge_kind`：`normal` / `light`
- `route`：`primary` / `secondary` / `rail`

派生出的 `bridge_type`：

| `bridge_type` | 组成 | 数量（无向边/格） |
|---|---|---:|
| `road_primary` | normal + primary | 38 条 |
| `road_secondary` | normal + secondary | 114 条 |
| `rail` | normal + rail | 29 条 |
| `light_road_primary` | light + primary | 1 条 |
| `light_road_secondary` | light + secondary | 15 条 |
| `light_rail` | light + rail | 1 条 |
| `full_hex` | 印制整格桥 | 6 格 |
| `full_hex_pontoon` | `A.49.7` 浮桥 | 1 格 |
| `candidate_primary` | 未决候选 | 9 条 |
| `candidate_secondary` | 未决候选 | 18 条 |
| `candidate_rail` | 未决候选 | 3 条 |

说明：`full_hex` / `full_hex_pontoon` 是格级类型，和 198 条格边桥是另计关系，不能相加。一个整格桥格可能仍有自己的格边桥，但统计桥型时按格级优先展示，不重复算作格边桥。

表内 normal 子型与 light 子型分列，所以 `road_primary` 38 不含 `light_road_primary` 1；按 `route` 汇总 primary 为 39。验收时两个口径都要一致：按 `bridge_type` 汇总能与 198 对上，按 `route` 汇总也能与 198 对上。

## 5. 功能需求

### FR-1 桥边明细

**优先级：P0**

在每个桥格 `hexes[hx]` 下新增 `bridges` 数组。每条非空桥边一条记录；双向各写一条，按 `(hex, to)` 排序对去重；`bridge_id` 是 P2 的可选稳定字段。

字段：

| 字段 | 类型 | 必填 | 说明 |
|---|---|---|---|
| `side` | string | 是 | `N/NE/SE/S/SW/NW` |
| `to` | string | 是 | 邻格 hex_id |
| `bridge_kind` | string | 是 | `normal` / `light` |
| `route` | string | 是 | `primary` / `secondary` / `rail` |
| `notank` | bool | 是 | 源库 `notank=1`；必须与 `bridge_kind=light` 一致 |
| `bridge_type` | string | 是 | 第 4 节派生值 |
| `source` | string/null | 否 | 保留源库 `source`，如 `manual` |
| `bridge_id` | string | 否 | P2：`E:<hexA>|<hexB>` 排序后的稳定 ID |

示例：

```json
"bridges": [
  {
    "side": "NE",
    "to": "A.49.6",
    "bridge_kind": "normal",
    "route": "primary",
    "notank": false,
    "bridge_type": "road_primary",
    "source": "manual"
  }
]
```

兼容要求：

- `hexsides` 的 `bridge`、`light_bridge`、`road_primary`、`road_secondary`、`railroad` token 保持不变。
- `light_bridge` 仍只在 `bridge_kind=light` 时写入，现有 `edge_cost` 装甲禁行逻辑不改。
- `bridge_nb` 继续只统计实桥邻格，不加入候选桥。

### FR-2 `route` 回填规则

**优先级：P0**

源库 `bridge_route` 只有 16 条无向边有值，不能直接当唯一来源。按以下顺序取值：

1. 非空 `bridge_route`
2. `rail_present=true` → `rail`
3. `road_class` 为 `primary` / `secondary` → 同名
4. `road` 字段为 `primary` / `secondary` → 同名
5. 都没有 → 构建失败，不允许写 `route=none` 的可通行桥

必须处理的例外：

- `C.41.35 ↔ C.42.35`：`road_present=false`，但 `road=primary`。必须回填 `route=primary`，并在 `hexsides` 中补 `road_primary`；否则这条桥只剩 `bridge+river`，路网和补给会漏掉。

校验：

- 198 条实桥全部有 `route`，且只能是 `primary/secondary/rail`。
- `bridge_route` 与 `road_class` / `rail_present` 冲突时构建失败。

### FR-3 轻桥与限重

**优先级：P0**

- `notank=1` 的 34 条定向边 = 17 条无向边，必须全部落成 `bridge_kind=light`。
- `notank` 与 `bridge_kind` 必须一一对应：`notank=true` ⇔ `bridge_kind=light`；不允许 34 条以外出现轻桥，也不允许 light 桥 `notank=false`。
- 轻桥的 `bridge_type` 必须是 `light_*`，现有 `light_bridge` token 继续写入。
- 规则层不改；现有“轻桥禁装甲”已由 `profile.gd` 的 `edge_cost()` 处理。

### FR-4 铁路桥

**优先级：P1**

- `rail_present=true` 的 30 条无向边必须落 `route=rail`，其中 normal 29、light 1。
- 现有 `railroad` token 保留；新增 `route=rail` 和可选 `rail_bridge=true`。
- 如果一条边同时有铁路和公路，`bridge_route` 优先；没有 `bridge_route` 时按 FR-2 的 `rail` 优先，并在构建日志里记一条“混合桥按铁路桥归类”，避免静默丢失。
- 本次数据中没有实际混合桥；该规则用于未来兼容。

### FR-5 整格桥与浮桥

**优先级：P1**

在每个整格桥 `hexes[hx]` 下新增 `bridge_hex`：

```json
"bridge_hex": {
  "bridge_type": "full_hex_pontoon",
  "full_hex": true,
  "pontoon": true
}
```

- `full_bridge_list` 的 7 格必须全部有 `bridge_hex`，其中 6 格 `bridge_type=full_hex`、`A.49.7` 为 `full_hex_pontoon`。
- `A.49.7` 必须同时满足：
  - `terrains` 含 `Full Hex Bridge`
  - `features` 含 `full_hex_bridge`
  - `bridge_hex.pontoon=true`
  - 绑定 `bridges.json.pontoon` 的 `id=A49.07`、`hex=A.49.7`
- 浮桥未建成前仍按现有 `pontoon_ready` 状态不可当全格桥使用；本需求不改变时点。
- `Full Hex Bridge` 格不计入 198 条格边桥的桥型数量。

### FR-6 候选桥独立层（已撤销，不实施）

**状态：2026-12-09 晚撤销。** 桥只有实桥与工兵临时桥；不再保留“候选桥”数据或 UI。以下内容仅作历史记录。

在每个候选桥格新增 `bridge_candidates` 数组；每条候选边一条记录，双向各写一条：

```json
"bridge_candidates": [
  {
    "side": "SE",
    "to": "D.11.32",
    "route": "secondary",
    "bridge_type": "candidate_secondary",
    "source": null
  }
]
```

要求：

- 源库 31 条无向候选边（62 条定向记录）；按格写双向共 62 条数组记录。其中 `B.23.33 ↔ B.23.34` 的 2 条记录已经是实桥（`B.23.33` 为全格桥格），必须从候选层剔除，最终 60 条数组记录 = 30 条唯一候选边。
- 未决候选按走线分：primary 9、secondary 18、rail 3。
- 候选层不得写 `bridge` token，不得写 `light_bridge`，不得进入 `bridge_nb`，不得让 `edge_cost` 返回可通行。
- 候选桥的 `bridge_type` 只能是 `candidate_*`，不能落成普通桥型。
- 候选桥可在盘面/编辑器用虚线或琥珀标记显示，但显示不得改变通行判定。

### FR-7 场景桥目录回填

**优先级：P1**

`data/works/ins/bridges.json` 现有 16 座 `catalog` + 1 座 `pontoon`，需补：

| 字段 | 说明 |
|---|---|
| `bridge_kind` | 格边桥用 `normal` / `light`；整格桥留空 |
| `bridge_type` | 第 4 节全部枚举；整格桥为 `full_hex` / `full_hex_pontoon` |
| `route` | `primary` / `secondary` / `rail` / `mixed` |
| `notank` | bool；轻桥为 true |
| `map_bridge_id` | 对应地图桥边 ID；整格桥用 `H:<hex>` |
| `catalog_id` | 保留现有 `id`，不改名 |

验收：

- 16 座 catalog 全部能匹配地图桥边或整格桥格。
- 21 条 `spans` 全部能对上地图桥边，0 条缺失。
- `pontoon` 对象补 `bridge_type=full_hex_pontoon`，`map_bridge_id=H:A.49.7`。
- 现有 `name`、`roll`、`image`、`spans`、`fullHex` 不改语义。

### FR-8 桥型元数据与可追溯性

**优先级：P1**

在 `map.json.meta` 增加 `bridge_db` 汇总，至少包含：

```json
"bridge_db": {
  "source": "It_Never_Snows/图片素材/map/_数据库/map_edges_v2.json",
  "bridge_edges": 198,
  "normal": 181,
  "light": 17,
  "by_route": {"primary": 39, "secondary": 129, "rail": 30},
  "candidates": 30,
  "candidate_by_route": {"primary": 9, "secondary": 18, "rail": 3},
  "full_hex": 6,
  "full_hex_pontoon": 1,
  "full_hex_total": 7
}
```

同时保留：

- `bridge_source`：源库 `source`（`manual` 82 条无向边，其他为 null）。
- `bridge_route_source`：`explicit` / `rail` / `road_class` / `road`。

`by_route` 的 primary 39 由三部分组成：normal primary 37、`C.41.35` 用 `road=primary` 回填 1、light primary 1；secondary 129 = normal 114 + light 15；rail 30 = normal 29 + light 1。三者在 `bridge_db` 和 `bridges` 明细里必须同口径，不能一处 38、一处 39。

### FR-9 构建校验

**优先级：P0**

`build_ins_map.py` 在写 `map.json` 前必须校验，任一失败则非零退出：

1. 11006 格，`hex_count` 与 `hexes` 数量一致。
2. 实桥无向边 198 条；normal 181、light 17。
3. 所有实桥 `route ∈ {primary, secondary, rail}`，无 `none`。
4. `notank=true` 的边数 = light 边数，且逐边一致。
5. 候选记录 31 条，剔除 `B.23.33 ↔ B.23.34` 后为 30 条；候选不得同时是实桥。
6. `full_bridge_list` 7 格全部有 `bridge_hex`；`full_bridge_pontoon` 是 `full_bridge_list` 的子集。
7. `bridges.json` catalog 16 座；21 条 spans 全部能匹配地图桥边。
8. `bridge_id` 若启用，198 条无向边 ID 唯一。

## 6. 兼容性与性能

- `map.json` 仍保留 `meta` + `hexes` 顶层结构；新增字段都是可选读，旧消费者不读也不受影响。
- 现有 `hexsides` token 继续作为规则层入口；新增 `bridges` / `bridge_candidates` / `bridge_hex` 只做明细和展示，不替换 token。
- `bridge_nb` 保持实桥邻格语义；候选桥另设 `bridge_candidate_nb` 或不写邻接缓存，禁止混入。
- 新增字段预计使 `map.json` 增加不到 100 KB（198 条实桥双向共 396 条记录 + 30 条未决候选双向共 60 条记录 + 7 个整格桥对象），不改变贴图尺寸，不需要重建 `assets/map/ins.png`。
- 构建必须保持确定性：同一输入生成同一 JSON；输出 `ensure_ascii=False`、`separators=(",", ":")`、LF 换行。

## 7. 验收用例

新增 `tests/test_ins_bridge_types.gd`，至少覆盖：

| 编号 | 检查 | 期望 |
|---|---|---|
| AC-1 | `map.meta.bridge_db.bridge_edges` | 198 |
| AC-2 | `normal` / `light` 边数 | 181 / 17 |
| AC-3 | 实桥全部有 route | 0 条 `none` |
| AC-4 | `E_Top.37.25` 的 SE 边 | `light_road_secondary`，`notank=true`，含 `light_bridge` |
| AC-5 | `E_Top.47.32` 的 NE 边 | `light_rail`，`route=rail`，含 `railroad` |
| AC-6 | `A.48.5` | `bridge_hex.bridge_type=full_hex` |
| AC-7 | `A.49.7` | `full_hex_pontoon`，`pontoon=true`，绑定 `A49.07` |
| AC-8 | `C.41.35 ↔ C.42.35` | `route=primary`，`hexsides` 含 `road_primary` |
| AC-9 | `B.23.33 ↔ B.23.34` | 候选层不存在；实桥层存在 |
| AC-10 | 未决候选 | 30 条：primary 9 / secondary 18 / rail 3 |
| AC-11 | 候选桥通行 | `edge_cost` 不返回可通行；`bridge_nb` 不含候选 |
| AC-12 | `bridges.json` | 16 catalog + 1 pontoon 全部有 `bridge_type` |
| AC-13 | 场景桥 spans | 21/21 匹配地图桥边 |

回归要求：

- `test_ins_map`、`test_ins_rules`、`test_ins_bridges`、`test_ins_road_ferry`、`test_ui_moves` 全过。
- 全量无 AI 回归 `PASS=2680 FAIL=0 ERR=0` 或更高，不允许新增 FAIL。
- 三条门禁：`check-layer-edges.ps1`、`check-master-discipline.ps1`、`check-series-provenance.ps1` 通过。
- `--headless --path . --quit-after 60` 无 SCRIPT ERROR。

## 8. 涉及文件

| 文件 | 改动 |
|---|---|
| `E:\Project_SCS\SCS\_工作文件\build_ins_map.py` | 读取 `bridge_kind` / `bridge_route` / `notank` / `bridge_candidate` / `full_bridge_*`，写 `bridges` / `bridge_candidates` / `bridge_hex`，加构建校验 |
| `E:\Project_SCS\SCS\data\works\ins\map.json` | 重建产物，新增桥型明细 |
| `E:\Project_SCS\SCS\data\works\ins\bridges.json` | 16 座 catalog + pontoon 回填桥型与地图绑定 |
| `E:\Project_SCS\SCS\tests\test_ins_bridge_types.gd` | 新增验收用例 |
| `E:\Project_SCS\SCS\tests\test_ins_map.gd` / `test_ins_rules.gd` | 如计数或样例受影响，只改数据样例，不降断言 |
| `E:\Project_SCS\SCS\docs\INS-专规接入.md` | 可选：补一段桥型数据说明 |
| `scripts/works/ins/profile.gd` / `scripts/core/game_state.gd` | 预期不改；如改，仅限读取候选层做展示，不改变通行规则 |
| `scripts/ui/board.gd` | P2 候选桥查看层：虚线琥珀 + 空心菱形，默认关 |

## 9. 风险与待确认

1. **`bridge_route` 覆盖率低**：只有 16 条无向边显式有值，必须依赖 `road_class` / `rail_present` 回填；实现时要把“推导来源”写进 `bridge_route_source`，避免以后误以为源库全都有。
2. **候选桥与实桥重叠**：`B.23.33 ↔ B.23.34` 同时出现在 `bridge` 和 `bridge_candidate`，必须按“实桥优先”剔除候选；不能两条都保留。
3. **整格桥与格边桥重复**：7 个整格桥格可能同时有格边桥记录，统计时必须分栏，不能把 `full_hex` 加进 198 条格边。
4. **浮桥时点**：`A.49.7` 印面是 Full Hex Bridge，但 Arnhem 浮桥未建成前不可用；本需求只补类型和绑定，不改 `pontoon_ready` 逻辑。
5. **场景桥目录命名桥不足**：`bridges.json` 只有 16 座命名桥，地图有 198 条桥边；本次只回填这 16 座 + 浮桥，不要求给所有小桥起名。
6. **文档旧数**：`说明.md` 仍是 24/31/55 的旧口径；实现时同步修正为 198 实桥 + 31 候选（未决 30），避免验收对不上。
7. **未来桥型扩展**：当前只有 normal/light；若以后出现“禁止重型武器”“仅步兵”等更细限重，`notank` 布尔不够，需要另加 `weight_limit` 枚举；本次不预设。

## 10. 完成定义

满足以下全部条件才算完成：

- `map.json` 中 198 条实桥都有 `bridge_kind`、`route`、`bridge_type`，17 条轻桥 `notank=true`。
- 实桥 198 条全部可通行；候选桥层已撤销，`map.json` 不再有候选记录，桥只有存在/不存在，工兵架桥另算。
- 7 个整格桥有 `bridge_hex`，`A.49.7` 正确标成 `full_hex_pontoon`。
- `bridges.json` 16 座 catalog + pontoon 全部有桥型和地图绑定，21 条 spans 全匹配。
- 构建校验、`test_ins_bridge_types`、全量回归、三条门禁、启动冒烟全部通过。
- `docs` 中的桥型口径与最终数据一致。

## 11. 实现记录（2026-12-09）

- `_工作文件/build_ins_map.py`：读取 `bridge_kind` / `bridge_route` / `road_class` / `rail_present` / `notank` / `full_bridge_*`，写 `bridges` / `bridge_hex` / `meta.bridge_db`；不写 `bridge_candidates`。写盘前执行第 9 节校验，失败非零退出。
- `data/works/ins/map.json`：11006 格；实桥 198（normal 181 / light 17，双向明细 396 条）；整格桥 7（6 `full_hex` + 1 `full_hex_pontoon`）。`meta.bridge_db.by_type` = 38/114/29/1/15/1，`by_route` = 39/129/30，与第 4 节表一致。
- `data/works/ins/bridges.json`：16 座 catalog + 1 座 pontoon 全部补 `bridge_kind` / `bridge_type` / `route` / `notank` / `map_bridge_id` / `catalog_id`；21 条 spans 21/21 匹配地图桥边。
- `tests/test_ins_bridge_types.gd`：AC-1~AC-14 全部通过；候选层移除后 59 项 PASS。
- 候选桥盘面图层已移除：`scripts/ui/board.gd` 不再有 `rebuild_bridge_candidates()` / `_draw_bridge_candidates()`，`scripts/app.gd` 不再有「候选桥」开关；盘面只画实桥与工兵桥。
- 回归：`test_ins_bridge_types`、`test_ins_map`、`test_ins_rules`、`test_ins_bridges`、`test_ins_road_ferry`、`test_ui_moves`、`test_ui_smoke` 全过；全量无 AI 回归 `PASS=2740 FAIL=0 ERR=0`；三条门禁通过；`--headless --path . --quit-after 60` 无 SCRIPT ERROR。
- `说明.md` 的 24/31/55 旧口径已改为 198 实桥 + 30 未决候选 + 7 整格桥，并补 v2 字段说明；`docs/INS-专规接入.md` 已补桥型数据段。

## 12. 2026-12-09 口径修正：桥按格边判，候选层已撤销

- 桥不是独立格级属性：同一格边同时有 `river` 与 `road` / `rail` 时，按该走线自动判为同等级桥；`light_bridge` / `notank` / `manual` 等由“特别规定”覆盖。
- `is_full_hex_bridge_hex` 只回答印制 Full Hex Bridge；普通格仍可在单条格边有桥，不能因为不是整格桥就判无桥。
- Enclosed 为格边全部 `sea_line` 且不是印制全桥格（地图外缘缺边按封锁边处理）；该格不允许存在桥。`InsProfile.is_full_hex_water_hex()` 实现，默认 Profile / 罗斯托夫返回 false。
- **候选桥层已撤销**：`map.json` 删除全部 `bridge_candidates` 与 `meta.bridge_db.candidates` / `candidate_by_route`；盘面删除「候选桥」开关、虚线层和 `has_bridge_candidate_layer()`。桥只保留实桥，工兵架桥走 `engineer_works` 单独绘制。
- `tests/test_ins_enclosed.gd` 增加“五条海线 + 一条陆地边不算全水”断言；`test_ins_bridge_types.gd` 断言不存在候选能力与候选字段；`test_ui_smoke.gd` 断言不存在候选桥开关。
