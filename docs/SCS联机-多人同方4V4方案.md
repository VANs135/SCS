# SCS 联机 · 多人同方（最多 4V4）方案研究

基线：`main` @ `bf113c7`（2026-12-24）。目标：一局同一方最多 4 名玩家，即最多 8 席（4V4），同时不破坏现有 1V1。

## 1. 结论

- **可行，且裁判内核已经按「方」而不是按「席」判权**：`MatchSession` 把席位映射到阵营（`seats: {seatId -> side}`），命令、待选、插入空袭、待结算炮击、初设、增援的校验都只比对 `side`。同一方的第 2–4 席天然拥有该方的全部操作权，不需要做用户系统或账号级权限。
- **工作量集中在三处**：① 待选只发给「首席」（`side_seat`，一行条件）；② 大厅与等待室硬编码 a/b 两席；③ 网页中继是单客席通道（桌面直连 TCP/TLS 传输本来就是按席位字典写的，不用改协议）。
- **规则层不动**：SCS 1.8、INS、罗斯托夫原文只用单数 "the player / owning player"，没有多人同方条款；4V4 定为平台口径「同方共管」——同队 4 人共执该方全部棋子和决定，先提交者生效。

## 2. 规则口径

核对原文（`_工作文件/rules/scs18.txt`、`ins11.txt`、`rostov.txt`）：

- 通规与专规的用词都是 "the player"、"the owning player"、"the firing player"、"the phasing player"；全文没有 two-player / team / multiple players 之类条款，也没有「同方多玩家如何分权」的规定。
- 因此多人同方属于桌面桌游式约定，**不产生任何规则改动、数值改动或战果分配规则**：该方的骰子、战果、待选仍由裁判按原规则生成和结算，只是「谁来点」变为队内任意一人。
- 如果以后把同一套东西带到 OCS《第三冬》，OCS 通规另有 2v2 战果分配条款（9.2 / 10.0a），那份要单独接入，不能和本方案的「同方共管」混用。

建议写进操作说明的一句话：

> 多人同方时，同队玩家共同执掌该方：任意队友都可以操作本方单位和作答本方待选；先提交者生效，其余队友界面自动同步。

## 3. 现状盘点：哪些已经能用，哪些卡在两席

### 3.1 天然支持多席（不用改或只改一行）

| 位置 | 现状 | 判断 |
|---|---|---|
| `scripts/net/match_session.gd:31` | `seats := {}` 席位→方；`setup_new(seat_map)` 收任意字典 | 8 席直接可用 |
| `match_session.gd:177-230` | `_handle_command` 取 `side := seat_side(seat)`，按 `side != active_side` 拦 | 同方各席均可下令 |
| `match_session.gd:271-286` | `_handle_answer` 只检 `decision.owner != side` | 同方各席均可作答 |
| `match_session.gd:89-93` | `side_seat(side)` 返回该方第一席 | 保留作兼容，另加 `side_seats()` |
| `match_session.gd:920-935` | **`_public_decision(seat)` 只把一个席位认作 owner（`side_seat(owner) == seat`）** | **唯一必须改的裁判逻辑**：改成 `seat_side(seat) == owner` |
| `match_session.gd:957-1030` | `view_for(seat)` 只按 `side` 过滤视图；`_public_reinf`、空袭视图都按 side | 同方 4 席看到同一份局面（SCS 无同方隐藏信息） |
| `match_session.gd:1130-1150` | `snapshot()` 直接存 `seats` 字典；`resume` 按存档恢复 | 8 席存档/恢复天然支持 |
| `app.gd:628-644` | `local_side` 取 `seat_side(seat)` / welcome 的 `side` | 客户端按 side 判权限，不分席 |
| `app.gd:13011-13018` | `_is_human_side(side)`、`_viewer_side()`、`_side_can_see()` 全按 side | 同方 UI 一致，私有窗归属不用重做 |
| `scripts/net/direct_host.gd:63-70, 687-740` | `join_tokens` / `resume_tokens` / `peers` / `local_boxes` 都是按 seat 键的字典；`_hello` 只查 `session.seats.has(seat)`；`make_invite(seat, …)` 任意席可出邀请 | 桌面直连传输层不用改 |
| `server/match_main.gd:96-178` | 配置 `seats` 任意字典；`_write_invites` 遍历 `session.seats.keys()` | 裁判进程不用改 |
| `scripts/net/protocol.gd:150-170` | 信封携带 `seat`，白名单与校验都不限定 a/b | 协议不用升版本 |

### 3.2 卡在两席的地方

| 位置 | 现状 | 影响 |
|---|---|---|
| `match_session.gd:927-932` | 待选选项只填给 `side_seat(owner)` | 同方第 2–4 席看不到选项、`mine=false`，无法作答 |
| `direct_host.gd:572-577` | `_first_offline_seat()` 任一席离线 → 全部命令 `ERR_PAUSED` | 8 人里一人切后台全盘停摆，不可接受 |
| `direct_host.gd:82, 86, 98, 494-504` | 网页中继是**单客席**：单个 `relay_guest_key`、单个 `_relay_conn` 伪连接、单个 `_relay_guest_online` | 网页 4V4 必须扩展 |
| `web/relay_server.mjs:200-330` | 房间模型 host / guest 两方、单 `guestKey`、`toHost`/`toGuest` 两条队列 | 同上 |
| `lobby_service.gd:58-94, 115-131, 336-367, 470-502, 932-951` | `seats: {a, b}` 写死；`hostSide`/`guestSide` 两方字段；`join_room` 只会填 a/b；`start_match` 只查 a/b 准备/在线/摘要；`attach_match` 只认 a/b 邀请 | 自建大厅 4V4 必须重画席位模型 |
| `web/relay_lobby.mjs:243, 279-302, 477-523` | 与 `lobby_service.gd` 同构的两席实现 | Web 大厅必须同步改（两份逻辑不能脱节） |
| `server/lobby_main.gd:64, 124` | 校验 `invites.has("a") and invites.has("b")` | 改为按已占席位逐一校验 |
| `scripts/ui/home.gd:1604, 1947-2010, 2516-2745` | 直连页只发 `b` 席邀请；等待室写死「房主 A / 客席 B」两席卡片、两席准备 | 等待室与直连页要改成 8 席花名册 |
| `app.gd:13642-13655` | 非本席待选文案写死「等待对手 / 对手正在选择」；被队友抢先操作时只弹红色「序号已过期」 | 体验层要区分敌我并改轻提示 |

## 4. 席位模型（建议）

- **席位命名沿用现有字典语义**：`seats = { "a": "allied", "a2": "allied", "a3": …, "b": "german", "b2": … }`。
  - 1V1 仍然只用 `a` / `b`：几十个联机验收测试、旧存档、旧邀请全部零迁移。
  - A 队（房主所在方）1–4 号位：`a`、`a2`、`a3`、`a4`；B 队：`b`、`b2`、`b3`、`b4`。
  - 席位是身份，不跟阵营绑定：`seat → side` 由 `seats` 字典决定，换边只改值不改键。
- **上限**：每方 `MAX_PER_SIDE = 4`，全房最多 8 席；允许 1v1、2v2、3v2、4v4 等任意组合（每方 1–4）。
- **配席规则**：
  - 建房：房主占本方 1 号位（`a`）；对手方从 `b` 起。
  - 加入（大厅）：玩家选边入席，该方从 1 号位起找空位，满 4 拒绝（`ROOM_FULL`）；公开房列表显示 `人数/8`。
  - 邀请（直连 / 私房）：每个空席一张绑定席位的一次性邀请（`SCS1:` 文本内含 `seat`，`direct_host.make_invite(seat)` 已支持）；也可为私房做一个「房间口令」变体（同一口令可入任意空席，40 人房桌游式）。两种任选其一，推荐先做逐席邀请——与现有直连体验一致、不引入新凭证类型。

## 5. 对局内语义（同方共管）

| 场景 | 规则 | 程序现状 / 需要做的事 |
|---|---|---|
| 常规命令（移动、战斗、炮击、空袭、工兵、增援、结束阶段…） | 任意队友可提交本方命令 | 已按 side 校验，直接可用 |
| 待选事项（战损、撤退、推进、超堆叠、增援停窗、桥、减损…） | 同方 4 席同时弹窗，谁先提交谁生效 | 改 `_public_decision` 让同方全体 `mine:true`；其余席收到 committed 后自动关窗/切下一项 |
| 双人抢答 / 抢操作 | 第二个人被拒，自动补同步到最新局面，不弹红字报错 | `client_session.gd:184-189` 已有 STALE_SEQ 自动 resync；`app.gd` 把同方冲突的拒绝降级为轻提示「队友已先一步操作，已同步」 |
| 1.6b 插入空袭、已宣布炮击反应窗 | 插入方/行动方=一方，同方任意席可执行 | 已按 side 判，`interrupt.side`、`pending_barrage.side` 都是方 |
| 初设 | 该方任意席可摆放、可确认 | `_do_setup_place` 按 `setup_side`，已可用 |
| 私有窗口 / 视图 | 同方看到完全一致的窗口与局面 | `view_for` 按 side；无同方隐藏信息 |
| 掉线暂停 | **按方判在线 + 宽限**（建议） | 现 `_first_offline_seat` 任一席离线即暂停。改为：一方只要还有 1 席在线，该方视为在线；只有当前需要该方动作（行动方或待选归属方）且该方全员离线超过宽限（如 90 秒）才暂停。1V1 时退化为现状 |
| 状态栏 | 显示本席与同队在线情况，如「盟军 2 号位 · 队友 盟1/盟3/盟4 在线」 | `app.gd:13447` 状态栏加一段 |
| 房主特权 | 只在等待室：改配置、踢人、开局；开局后无特权 | 现 `update_room`/`kick_guest` 已按 `found.seat == "a"` 判房主，沿用 |

暂停文案也要跟着改：`protocol.gd:124` 的 `ERR_PAUSED` 现在写「对手掉线…」，多人局应改为「对方队伍已全部掉线，对局已暂停；等队友/对手回到席位后继续」并在 `direct_host` 里带具体哪一方。

## 6. 分层改造清单

### 6.1 裁判内核（小改，约 0.5–1 天）

`scripts/net/match_session.gd`

1. 新增 `func side_seats(side: String) -> Array`（返回该方所有席位），保留 `side_seat()` 返回第一个，旧测试不动。
2. `_public_decision(seat)`：`if side_seat(owner) == seat:` → `if owner != "" and seat_side(seat) == owner:`。同方 4 席都拿到 `options` 与 `mine=true`。
3. （可选）`view_for(seat)` 加 `"seats": {"mine": seat, "teammates": [...], "all": seats}` 给状态栏显示；同方 4 席的 `view_for` 内容相同，`_broadcast` / `_handle_command` 里可按 side 缓存一份再复制（省 3/4 序列化与摘要计算）。
4. 既有 `_restore` / `snapshot` / `resume` 不动。

不需要改：`_handle_command`、`_handle_answer`、`_do_*`、`_do_end_phase`、`_begin_air_interrupt`、`_public_reinf`、`airdrop_net.gd`。

### 6.2 桌面直连 4V4（约 1–1.5 天）

`scripts/net/direct_host.gd`

- `_first_offline_seat()` 改为 `_blocking_offline_seat(kind, side)`：按「方」判在线 + 宽限计时；`ERR_PAUSED` 文案按方/按队。
- `local_attach` 可保持单本机席（房主只坐 1 席）；若想做「同机两人同队」再把 `local_seats` 改集合（可选）。
- 其余（令牌、邀请、`_hello`、`_welcome`、`is_seat_online`）不再限定席数。

`scripts/net/direct_match.gd` + `scripts/ui/home.gd`

- `_create_direct_host` 建房时按席位表创建 `seats`（1v1 默认 `a`/`b`；多人按人数生成 `a/a2/…` 与 `b/b2/…`）。
- 直连页：8 席花名册（席位、昵称、阵营、在线/已入席），每个空席一个「复制邀请」按钮；重发邀请；房主可踢人（可选）。

### 6.3 自建大厅（约 1.5–2 天）

`scripts/net/lobby_service.gd`

- 房间改为 `seats: {seatId: {...}}` 动态字典 + `maxPerSide: 4`；删除 `guestSide` 作为唯一真源（改为从 `seats` 派生，保留字段兼容旧客户端读取）。
- `create_room`：建 `a` 席；`join_room(code, player, …, side)`：按所选方找空位（1 号空则首席，否则 `x2…x4`），满员 `ROOM_FULL`；私房邀请改为每席一次性的邀请 token 列表或房间口令（见 §4）。
- `update_room`：`hostSide` 换边改为「整队交换」——所有席位 `side` 互换，清空全员准备；不再需要 `swapProposal` 单独同意（多人时改为「改配置即清准备」，不准备就是否决）。
- `set_ready`、`start_match`：准备/在线/摘要校验遍历所有已占席位；开局条件 = 两侧各 ≥1 席、所有已占席位在线且 ready、摘要一致；`start_match` 返回完整 `seats` 字典。
- `attach_match`：只收已占席位的邀请（不再写死 `["a","b"]`）；`lobby_main.gd:64/124` 同步改为「每个已占席位都有邀请」。
- `kick_guest` → `kick_seat(seat_token, target_seat)`；`leave_room`、`_reset_ready`、`_public_room`、`_public_listing`（人数）、`export_state/import_state` 遍历所有席位。

`web/relay_lobby.mjs`：与上面逐条对齐（它是同一套大厅逻辑的 Web 版，`lobby_service` 改完必须同步，否则桌面与网页房间不互通）。

`scripts/ui/home.gd`：等待室两席卡片 → 两列 4 行花名册（每行：席位、昵称、在线、准备状态；房主可改阵营/踢人）；提示文案按 `已入席人数/8` 显示；房号/加入页加「选边」按钮（有空的方才能选）；`home.gd:2533` 等 `== "a"` 的判房主逻辑保留。

### 6.4 网页中继与 Web 大厅（约 2–3 天，桌面版可后置）

`web/relay_server.mjs` + `scripts/net/direct_host.gd`（中继路径）+ `scripts/net/relay_client.gd`

- 房间从 `hostKey + guestKey + toHost/toGuest` 改为 `hostKey + guests: {seat: {key, toGuest[], seqGuest, seen}}`：
  - 房主 `send` 带 `[{seat, text}]`，服务端按 `seat` 投到对应客席队列；房主 `poll` 收所有客席上行并带 `seat` 标记。
  - 客席用自己的 `key` 轮询；`peerOnline` 按席统计，房主端汇总为「各席在线」。
- `direct_host.gd` 中继路径：`relay_guest_key` 单值 → 每席一键；`_relay_conn` 单个伪连接 → 每席一个伪连接（或按 `seat` 分流到各自字典）；`_relay_outbox` 条目带目标 `seat`。
- 邀请里 `relayKey` 改为该席的 key；`make_invite` 已按席生成，改动集中在 key 的取用。
- 备选方案（不改中继服务端）：房主为每个远端席位各开一间中继房（多路复用）。缺点是房主浏览器要维持 7 条长轮询连接，HTTP/1.1 每源 6 连接上限会互相挤占，**不推荐**。

### 6.5 局内体验（约 0.5–1 天）

`scripts/app.gd`

- `_net_show_decision` 非 `mine` 文案按 `owner == local_side` 区分：「队友正在选择：…」/「对手正在选择：…」。
- 同方冲突拒绝（`STALE_SEQ` / `BAD_DECISION` 且 `owner == local_side`）→ 轻提示「队友已先一步操作，已同步」，不弹红字；`_net_poll` 里已有自动 resync 链路。
- `_net_refresh_status` 加同队在线摘要（`view.seats`）。
- 其余（初设、选择窗、盘面高亮、私有窗门禁）已按 side，无需改。

## 7. 分阶段与工作量（1 人全职口径）

| 阶段 | 内容 | 主要文件 | 估时 |
|---|---|---|---|
| M1 | 裁判内核：`side_seats`、同方待选广播、会话级 8 席用例 | `match_session.gd`、`tests/test_net_team_*.gd` | 0.5–1 天 |
| M2 | 桌面直连 4V4：席位生成、8 席花名册、逐席邀请、按方在线暂停 | `direct_host.gd`、`direct_match.gd`、`home.gd` | 1–1.5 天 |
| M3 | 自建大厅 8 席：入席选边、准备、开局、踢人、换边清准备、`lobby_main` 校验 | `lobby_service.gd`、`lobby_main.gd`、`home.gd` | 1.5–2 天 |
| M4 | 网页中继多客席 + `relay_lobby.mjs` 对齐 + Web 客户端 | `relay_server.mjs`、`direct_host.gd`、`relay_client.gd`、`relay_lobby.mjs` | 2–3 天 |
| M5 | 局内体验：队友在线、抢答轻提示、等待文案 | `app.gd` | 0.5–1 天 |
| M6 | 回归与验收：现有 2 席全量回归 + 8 席会话/大厅/中继/UI 用例 + 本地 8 客户端联跑 | `tests/` | 1–1.5 天 |

- **最小可玩（仅桌面直连 4V4：M1+M2+M5 精简+M6 部分）约 3–4 天**；自建大厅 + 网页中继全量约 **6.5–10 天**。
- 作品规则层零改动：不需要逐剧本重验 20 个联机剧本的规则，只需验权限/同步/席位层。

## 8. 验证清单

1. **会话 8 席**：`seats = {a,a2,a3,a4: 方1, b,b2,b3,b4: 方2}`；初设、移动、战斗、突袭、炮击/反应窗、插入空袭、增援、待选——同方任意席提交都通过，敌方席被 `WRONG_SEAT` 拒绝；同方任意席作答生效，其余席随 committed 关窗。
2. **抢答/并发**：两个队友对同一 decision / 同一 seq 同时提交 → 先到生效，后到 `STALE_SEQ`/`BAD_DECISION` 并自动 resync 到最新局面，最终 `viewDigest` 全员一致。
3. **掉线策略**：同方 3 席在线 1 席离线 → 不暂停；该方全员离线且轮到该方 → 宽限后暂停，回来后恢复；1V1 行为与现状一致。
4. **大厅**：8 席入席/满员拒绝/准备不全不能开局/全员准备可开局/中途离席清准备/踢人/换边清准备/摘要不一致拒绝；`relay_lobby.mjs` 同步用例。
5. **直连**：TCP 8 席 invite/hello/welcome/reconnect；中继多客席收发与在线统计。
6. **存档恢复**：8 席存档恢复后 `seats` 一致、待选归属与序号一致。
7. **回归**：现有 `tests/test_net_*.gd`、`test_net_accept_*.gd` 全部 2 席用例保持通过。

## 9. 需要拍板的决策

1. **同方权限**：A 共享指挥（推荐，任何队友都能操作本方任意单位并作答，先到先得）；B 仅队长确认关键步（战斗结算、结束阶段等）；C 按编队分区（重，不建议）。
2. **掉线策略**：A 按方在线 + 90 秒宽限（推荐）；B 维持任一席离线即暂停。
3. **首期范围**：先做桌面直连 4V4（3–4 天），还是直连 + 自建大厅一起做；网页中继是否同批。
4. **私房邀请**：逐席绑定邀请（推荐，沿用 `SCS1:` 机制），还是改为房间口令（一个口令入任意空席）。
## 10. 首期落地（共享指挥 + 按方在线 + 大厅版 + 联机 PVE）

已按拍板口径落地（桌面大厅版；网页中继大厅仍是 1V1）：

- **大厅（`lobby_service.gd` / `lobby_net.gd` / `lobby_client.gd` / `server/lobby_main.gd`）**
  - `create_room(..., max_per_side=4, ai_sides={})`：桌面建房每方 4 席（`a,a2..a4` / `b,b2..b4`，最多 8 人）；1V1 旧调用默认 `max_per_side=1` 行为不变。
  - `join_room(..., side_pref)`：不指定时按“哪边人少补哪边”自动入席（顺序 `b, a2, b2, a3, b3, a4, b4`，第 2 人仍是 `b`）；指定阵营时只在该方空席里分配；AI 方不可加入；满员回 `ROOM_FULL`。
  - `update_room({"aiSides": {对手方阵营: 难度}})`：房主把对手方设为 AI（新兵/老兵/王牌/史实）；对手方还有真人在座时 `SEAT_TAKEN`；换作品/换边/同意换边自动清掉不再合法的 AI 配置。
  - `kick_guest(token, target_seat)`：房主可逐席清空 `a2..b4`（不能清房主 `a`）；`reply_side` 改为对家方任意席（`b` 派）都能同意/拒绝换边。
  - 换边同意判定（`_has_guest` / 等待室 `_lobby_has_other_players` / `_lobby_reply_side`）只认 `b` 系席位：同方队友 `a2..a4` 不算对手方，房主 + 队友或 AI 对手时换边直接生效，不再挂起没人能答的提议；等待室的“同意/拒绝”按钮也只给 `b` 席显示。
  - `start_match` 返回 `seats`（只含人类席位）与 `aiSides`；准备/在线/摘要校验按全部人类席位；AI 方免在座。
- **裁判进程（`match_launcher.gd` / `server/match_main.gd`）**：把 `aiSides` 写进裁判配置，恢复存档时校验席位表与 `aiSides` 一致。
- **裁判核（`match_session.gd`）**
  - `setup_new(..., ai_map)` / `snapshot()` / `resume()` 持久化 `aiSides`，并一起存取 `aiReport` / `aiReportSeq`（收官报告先于 boundary 检查点落定，裁判进程重启续局不丢「上一行动」）。
  - `side_seats(side)` 取同方全部席位；`_public_decision(seat)` 对归属方全部席位都发 `mine=true` 与同一份 `options`（同方任意一席先提交先生效，后手拿旧待选被 `STALE_SEQ`/`BAD_DECISION` 拒）。
  - **联机 PVE**：`pump_ai_beat()` 每拍推进 AI 方一步（初设→待选自动作答→移动/战斗/结束阶段），每次提交都走正常 `snap→persist→广播 committed` 链路；归属 AI 的待选（战损/撤退/推进/超堆叠/爆桥/减损）由 AI 自动答；归属人类或人类插入空袭/已宣布炮击时停表等人；AI 方增援走 SimpleAI 直接落位（不给 AI 弹增援待选窗）。
  - **联机 PVE 初设门禁**：`setup_active` 且初设方是人类（INS 5.4–5.7/5.12、5.8 等初设方与行动方不同方）时 AI 停表，等人类 `setup_confirm` 走完 `_finish_setup()→_begin_turn()` 再接手，避免被重置后白打一回合。
  - **联机 PVE 增援收尾**：AI 方增援阶段结束前按单机托管 `_staff_auto_settle_reinforcement` 同口径收尾——1.9b 空袭拆分默认不拆（`declare_air_split(side, 0)`）、1.11 补充兵 `apply_replacements` 自动落地，再 `end_phase()`。
  - AI 提交落盘失败时 `_ai_commit` 回带 `detail`（含“落盘失败”）并置 `_ai_stalled` 停表；`DirectHost._pump_ai` 记 `last_error = "AI 停表：…"`，不每拍空转重试。
- **联机 PVE 与单机 PVE 同流程（只是人类方多了几个席位）**
  - 口径：单机 PVE 的界面流程在联机 PVE 原样生效——同一个人机界面、同一套 AI 难度词汇（新兵/老兵/王牌/史实）、同口径的 AI 回合表现；差别只有人类方 1–4 席共管同一方，AI 方仍由裁判进程代打。本机（房主/客机）只做展示与提交，**不做任何本地代打**。
  - 裁判视图 `view_for` 新增 `aiSides`（side→难度）、`aiReport`、`aiReportSeq`：只在「行动权从 AI 方转出」那一刻记录 `ai.report()` 与那次提交的序号（`_ai_commit` 比对 `before` 快照的 `active_side` 是 AI 方、结束后是非 AI 方；单机 `_ai_turn` 结束时同一口径）。人类回合里 AI 应答防守待选（战损/撤退/减损等）同样走 `_ai_commit`，但不记报告、不推进序号，避免把上一手旧报告再 toast 一遍。
  - 客户端 `app.gd`：
    - `net_ai_sides` 从视图/裁判核同步；`_is_net_pve()` 为真时 `_is_pve()` 也为真，并同步 `ai_side` / `ai_difficulty` / `_ai_last_report`（`_net_sync_ai_view`）。
    - 顶栏 AI 芯片在联机 PVE 显示难度与「上一行动」（芯片可接收悬停，tooltip 才会弹出；单机同理）；AI 半回合报告到达时给人类席位 toast 一次（`AI 方名 · 报告`，进盘/重连首帧不补弹旧报告）。
    - 状态栏 AI 回合显示「AI 行动中（方名）」（AI 待选时「AI 思考中」），不再写「等待对手」；归属 AI 的待选小条同样写「AI 思考中 / AI 正在选择：…」，不借用 PVP 的「等待对手 / 对手正在选择」。
    - 联机 PVE 的 AI 半回合里结束按钮与单机 `_ai_running` 同口径写「AI 行动中」并置灰（本席正插入 1.6b 空袭时结束按钮用来放弃剩余空袭，保留原阶段文案）。
    - 本机代打类单机分支一律排除联机（`_maybe_auto_setup_ai` / `_answer_ai_aa` / `_maybe_ai_bridge` / `_refresh_repl_window` 自动补兵 / `_open_step_loss_choice` 本机代选 / 防空自动作答入队），联机 PVE 的这些动作全部由裁判 `pump_ai_beat` 答复。
    - 直连房主「对手未连接/暂时离线」改为按对手方人类席位判定：对手是 AI（无对手方席位）不再误报；4V4 时对手方任一席在线即不算掉线。
- **直连（`direct_host.gd`）**：`poll()` 按 90ms 节拍泵 AI 并广播给全部人类席位；掉线改为按方判定——同方任一人在线就不暂停，整方离线超过 `SIDE_GRACE_MS=90s` 才以 `ERR_PAUSED` 暂停；AI 方视为在线。
- **等待室 UI（`home.gd` `_render_net_wait`）**
  - 席位表两列（左房主方 `a/a2..a4`，右对手方 `b/b2..b4`），空槽显示“等待加入”，已入席行显示阵营/在线/准备，房主可逐席点“清空”。
  - 房主顶部第二行新增 `WaitPerSideOpt`（`人数 · 1V1 / 2V2 / 3V3 / 4V4`，修改房间 `maxPerSide`）与 `WaitModeOpt`（`模式 · PVP 真人` / `模式 · PVE 新兵/老兵/王牌/史实`，PVE 即对手方 AI 代打）；非房主与网页中继大厅（固定 1V1 真人）只读显示人数与模式。
  - 大厅 `update_room` 支持 `maxPerSide` 补丁：缩小前检查高番号席位（含离线/同方队友）是否有人占座，有人则拒绝 `SEAT_TAKEN`；扩容补齐空席、缩容裁掉空席，保留已占席位凭证；改人数推进 rev 并清空全员准备。私房改人数后房主端自动重取一次邀请，避免满席吊销后复制到失效凭证。
  - 对手方为 AI 时右列显示单个 AI 席（难度名），开局条件改为全部人类席位在线且已准备；邀请条改口「私房邀请（复制给同方队友）」（此时没有对手方席位可邀）。
  - 桌面建房带 `max_per_side=4`；换边提议由对家方任一席同意/拒绝。
  - 896×414 布局收紧（头部 100 高、席位行 38 高、邀请条 32 高），4V4 满 8 席时邀请条与状态行仍在屏内；等待室不再显示“修订 N”调试字样。
  - 桌面私房邀请改为打包串 `SCS-LOBBY:<房号>:<凭证>`，“复制邀请”一次复制，对方粘在房号栏或邀请栏都能拆出房号与凭证（旧的房号+邀请分填仍兼容）；公开房不再显示“私房邀请生成中”，改为“公开房 · 已在大厅公开列表，可直接加入”。
  - 其他席位收到房主改作品/剧本/阵营/对手设置/人数时，状态行给出“请重新准备”的变更提示（仅座位/准备变化不提示）；房主的下拉修改被大厅拒绝时整页重建，选项回到服务端真实值。
  - 等待室离房语义：房主点“离开房间”立即解散房间（`leave_room` 返回 `closed=true` 并释放房号，客户端清空本地席位回大厅），不再留下可被重新加入的“无房主”房间；客席离开仍保留席位 90 秒可凭原凭证重进；对局中任何席位离开仍只标离线保留席位。房主关房后，客席下一次 `room_info` 收到 `NO_ROOM`/`ROOM_CLOSED` 时立刻退回大厅并提示“房主已关闭房间”。
  - 若连到未包含本日改动的大厅服务端，旧版不认 `maxPerSide` 会返回 `BAD_CONFIG`“没有可改的配置”；客户端状态行会明确提示“当前大厅服务端版本较旧，暂不支持改人数，请更新大厅服务端”。大厅服务端需与客户端同批升级后改人数与房主离房关房才生效。
- **大厅页体验优化（`home.gd` `_render_lobby`）**
  - 公开房列表等待中优先排序，显示 `已入席/总席位 人` 与 `对手AI`，最多 4 行一页，超出用 `‹ 页码 ›` 翻页（`LobbyRoomsPrev/LobbyRoomsPage/LobbyRoomsNext`）。
  - 停留在大厅页时每 4 秒自动刷新公开房（正在输入房号/邀请时不抢刷新；自动刷新失败静默）；`hello` 回包带 `rooms` 时直接填充，不再补发一次 `list`。
  - 桌面大厅新增“你的称呼”输入（`LobbyPlayerIdEdit`），清洗后落盘 `user://scs_lobby_profile.json`，建房/加入时作为玩家名；替代写死的“指挥官”。

**已知边界（首期不做）**：网页中继大厅/中继多客席（`web/relay_lobby.mjs` 仍 2 席）；AI 方炮击沿用单机路径（直接结算，人类看不到反应窗/插入空袭窗口）；AI 方不走增援弹窗（SimpleAI 自行落位关窗）；联机 PVE 的参谋坞 / DeepSeek 参谋室 / 参谋托管 / 编制 AI 仍只在单机开放（这些工具直接改本地 `GameState`，接入联机需先把整批命令改成裁判协议）；AI 行棋为裁判逐拍下发快照（90ms/步），没有单机 `_ai_walk` 的逐格走路动画。

**回归**：`tests/test_net_pve_flow.gd`（视图下发 aiSides/aiReport/序号；客机识别联机 PVE、AI 芯片/难度/上一行动且可悬停、AI 回合结束按钮写「AI 行动中」、AI 归属待选写「AI 思考中/正在选择」而 PVP 仍是「等待对手」、报告 toast 只弹一次、进盘首帧不补弹、不本地铺 AI 初设；等待室 AI 对手邀请条措辞；直连房主 AI 对手不误报掉线/真人离线提示；人类回合内 AI 应答防守待选不重写报告、不推进报告序号）、`tests/test_net_multi_seat.gd`（大厅 4 席/AI 配置/仅队友换边/AI+队友换边/a2 席换边守卫/裁判核同方共享提交/续局）、`tests/test_net_pve_ai.gd`（联机 PVE AI 驱动 33 步走完一手并交还行动权；续局保留上一手报告与序号；INS 5.4/5.8/5.12 初设门禁；AFB 5.0 AI 方 1.9b/1.11 增援收尾；落盘失败 detail 与停表）、既有 `test_net_ui_clicks` / `test_net_ui_updates` / `test_net_ui_sync` / `test_net_move_ui` / `test_net_reinf_ui` / `test_net_game_over_ui` / `test_net_afb_repl_ui` / `test_ai_framework` / `test_ai`、`test_net_lobby_service`（130 项）、`test_net_server_ui`、`test_net_lobby`、`test_net_lobby_multi`、`test_net_lobby_rejoin`、`test_net_lobby_reconnect`、`test_net_lobby_entries`、`test_net_lobby_lock`、`test_net_lobby_match`、`test_net_lobby_plain`、`test_net_heartbeat`、`test_net_match_flow`、`test_net_setup_auto` 全部 0 失败。
