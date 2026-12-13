# 联机与无头训练接口

> 联机部分为早期设想。当前建议及无头进程实测见 [SCS 联机方案](SCS联机方案-P2P直连与服务器大厅.md)。下文保留训练接口思路和早期协议示例。

两个问题一起回答：**联机怎么连**（P2P / 主机权威 / 服务器）和**怎么给 AI 留训练接口**（Linux 无头、神经网络）。两者共用同一套前置：可序列化的对局快照 + 一套动作词汇表 + 可注入的种子。先把这三件做了，联机和训练都是接线。

## 1. 结论

| 问题 | 结论 |
| --- | --- |
| 拓扑 | **主机权威（star），不是 P2P 网状，也不是实时锁步**。主机可以是玩家之一（listen server），也可以是无人值守的无头进程。 |
| 传输 | 桌面/安卓：`ENetMultiplayerPeer`（UDP）。将来要网页版：`WebSocketMultiplayerPeer`（TCP 443，穿一切防火墙）。 |
| 要不要架服务器 | 两人、同网或能端口转发：**不用**。异地/手机 4G/异步回合：架一台 1 vCPU 的无头服，或者干脆走 HTTP 轮询房间（你斯摩棱斯克那套），回合制下异步比长连接更合适。 |
| 同步什么 | 发**指令**（intent）和**事件**，不发整盘状态。快照只在加入、重连、校验失败时发。 |
| 骰子 | 由权威掷，结果随事件广播。这样不需要两边 RNG 字节级一致，也不给客户端改骰子的机会。 |
| 训练接口 | 无头进程 + **loopback TCP + 定长二进制观测 + 动作掩码**，Python 侧包成 Gymnasium/PettingZoo AEC 环境。不要用 JSON 传整盘。 |

## 2. 为什么不是 P2P 锁步

SCS 这类兵棋的特点决定了它跟 RTS/FPS 完全不是一回事：

- 回合制、阶段制，一次动作的粒度是「一门炮打一格」「一堆走一格」，不是 60Hz 输入。
- 公开信息，没有战争迷雾，不存在「我只同步你视野内的东西」。
- 规则完全确定，掷骰是唯一的随机源。

所以不需要预测、回滚、输入延迟补偿、增量状态压缩这一整套实时同步机制。真正需要的是：**一个说了算的地方**（校验动作合法、掷骰、结算）、**断线能接回**、**能复盘/观战**。这三件事用「指令 → 事件 → 快照」三段式最省事。

两人局用不到网状 P2P。三人以上、且要同时行动时才值得考虑锁步，本作不需要。

## 3. Godot 里具体怎么写

### 3.1 最小骨架

```gdscript
# 房主 / 无头服
var peer := ENetMultiplayerPeer.new()
peer.create_server(7777, 2)          # 两人局，最多 2 个连接
multiplayer.multiplayer_peer = peer

# 客机
var peer := ENetMultiplayerPeer.new()
peer.create_client("1.2.3.4", 7777)
multiplayer.multiplayer_peer = peer
```

```gdscript
@rpc("any_peer", "call_remote", "reliable")
func submit(seq: int, cmd: Dictionary) -> void:
    var from := multiplayer.get_remote_sender_id()
    var side := seat_side(from)                  # 这条连接坐哪一席
    if cmd.get("side", "") != side:              # 只准动自己的兵
        return
    if seq != state.seq:                          # 幂等 + 防重放
        rpc_id(from, "resync", state.snapshot())
        return
    var events := rules.apply(state, cmd)         # 和本地单机完全同一套代码
    state.seq += 1
    rpc("applied", state.seq, events)             # 事件回放，不需要整盘
```

要点：

- **不要**用 `MultiplayerSynchronizer` 同步 140 个单位 / 2000 格。节点级复制在这个粒度上又慢又难控版本。
- `@rpc` 一定要查 `get_remote_sender_id()`，否则客机可以替对手发指令。
- 每条指令带 `seq`：乱序、重发、断线重连都靠它对齐。
- 事件里带 `{seq, kind, payload, dice:[...]}`，客户端照着重放即可；只有加入/重连/`state_hash` 不一致时才发整盘快照。

### 3.2 重连与校验

- 加入：`hello` → 服务器回 `{seat, snapshot, seq}`。
- 每条事件后带 `hash = md5(sorted_json(state))`；客户端算出来不一致就 `resync`。这个哈希同时是训练侧「同一 seed 必须同一结果」的断言工具。
- 快照 JSON 里带 `schemaVersion`，版本不匹配直接拒绝而不是崩。

### 3.3 要不要架服务器

| 方案 | 成本 | 适用 | 坑 |
| --- | --- | --- | --- |
| 房主当主机（listen server） | 0 | 同 Wi-Fi、朋友之间、端口能转发 | NAT/CGNAT；安卓 4G 基本连不进来；房主掉线即散局 |
| 无头服（VPS） | 1 vCPU/1GB，¥30–60/月 | 异地、手机、想要稳定房号 | 只需开放一个 UDP 端口；导出 Linux 版加 `--headless` 跑 |
| 中继/托管（Steam、Edgegap、Hathora） | 按量 | 要大厅、匹配、全球节点 | 引入第三方 SDK，论文项目不值得 |
| HTTP 轮询房间（斯摩棱斯克那套） | 近零（Supabase / Workers / 一台小服） | 异步回合、手机随时进出、不需要长连接 | 没有实时性；需要 `seq` CAS 防并发写 |

**判断线**：如果「两个人同时在线、下完一局就走」是主场景，先做 listen server，一个下午就能通；如果「今天下两回合，明天再接着下」是主场景，直接做 HTTP 房间，反而不用维护长连接和重连逻辑。你这个游戏是回合制，异步方案的实际体验通常更好。

## 4. 训练接口：先补三个前置

现状（已核对代码）：

- `GameState` **没有** `to_dict()` / `from_dict()`，只有 `load_all` / `load_work`，重开一局要重新读表。
- 动作是命令式的（`move_unit`、`resolve_barrage`……），没有可枚举的「合法动作列表」。`SimpleAI` 直接调这些函数。
- ~~`game_state.gd` 里 `rng.seed = 1941` 写死~~ **已改**：`load_work(work, scenario, seed)`，seed=0 每局随机、非 0 复现，`roll_d6()` / `roll_2d6()` 是唯一骰子入口。
- **已有半成品**：撤回功能实现了 `GameState._capture_state()` / `_restore_state()`，深拷贝全部可变状态（单位、控制区、进入记录、损失、日志、炮击计数、增援游标），约 0.25 ms 一次。`to_dict()` 可以直接在它上面加一层 JSON 序列化，`from_dict()` 复用 `_restore_state()`。

所以顺序是：

1. **快照**：`to_dict()` 存 `{schema, seed, seq, turn, phase, active_side, weather, unit_state, control, vp, air, eliminated, log_tail}`；`from_dict()` 重建，不读盘。验收：`from_dict(to_dict(x))` 后 `state_hash` 相同，且继续下 20 步结果一致。
2. **动作词汇表**：一个 `Decision`（字典即可）：`{k:"move", u:"id", t:"34.21"}` / `{k:"barrage", u, t}` / `{k:"combat", t, us?}` / `{k:"overrun", u, t}` / `{k:"air", t}` / `{k:"end"}`。配套 `legal_decisions(side) -> Array` 和 `apply_decision(d)`。UI、SimpleAI、RL、LLM 全部走这一个入口，规则只实现一次。
3. **可注入种子**：`load_scenario(..., seed)`，默认取系统时间或房号派生。

## 5. 无头环境协议

### 5.1 为什么用 loopback TCP 而不是 stdin

Godot 4 读 stdin 只有 `OS.read_string_from_stdin()`（读到 EOF 才返回），做不了「一行一条请求」的长连接。开一个 `127.0.0.1:PORT` 的 `TCPServer`，用换行分隔 JSON 最省事，还能一个进程跑多个环境。

```
→ {"op":"reset","seed":7,"work":"rostov-41","scenario":"2.4"}
← {"ok":true,"side":"axis","turn":11,"phase":"PRE_BARRAGE"}
→ {"op":"legal","side":"axis"}
← {"n":37,"actions":[{"k":"barrage","u":"a-12","t":"35.24"},…,{"k":"end"}]}
→ {"op":"step","side":"axis","i":3}
← {"reward":0.0,"done":false,"hash":"9f3c…"}
→ {"op":"obs","side":"axis"}
← <length-prefixed binary planes>
```

- 动作用**下标**传，不回传整条指令；掩码就是「前 n 个里的合法位置」。
- 观测走二进制：`62×35×channels` 的 uint8 平面（地形 id、归属、步数、DG、OOS、双方 ZOC、VP），一个通道 2.1KB，8 通道约 17KB，比 JSON 小两个数量级。长度前缀 + 裸字节，Python 侧 `np.frombuffer` 直接读。
- 一局结束 `done=true` 时附 `result`（VP、胜负档位），用于 reward 与统计。

### 5.2 Python 壳

```python
class ScsEnv(gym.Env):
    def reset(self, *, seed=None, options=None):
        self.sock.send({"op": "reset", "seed": seed})
        return self._obs(), {"action_mask": self._mask()}

    def step(self, i):
        r = self.sock.send({"op": "step", "i": int(i)})
        return self._obs(), r["reward"], r["done"], False, {"action_mask": self._mask()}
```

- 两席交替 → 对应 PettingZoo 的 **AEC**（`agent_selection` 就是 `state.active_side`），比 Parallel 自然。
- 阶段内的子决定（炮击→移动→战斗→突击→结束）都是同一个离散空间里的动作，**不需要每个阶段一个网络头**。
- 并行：起 N 个无头进程（N≈核数/2），每个进程内顺序跑 K 局；GDScript 单局模拟量级是几十到几百毫秒，先测再优化。

### 5.3 速度与收口

- 先量：`100 局随机自对弈` 的总耗时。若单局 > 300ms，瓶颈通常在 `reachable()` / ZOC / CRT 查表这几个循环。
- 真到瓶颈再把热循环挪进 GDExtension（C++），**动作接口不动**；不要为了训练用 Python 重写规则，两份规则一定会漂。
- 训练机的 GPU 与模拟机解耦：模拟跑 CPU（无头、无渲染），Python 侧批量收轨迹。

## 6. 神经网络怎么落地

- **训练**：Python + PyTorch，环境就是上面的 `ScsEnv`。第一版就做「离散动作 + 掩码 + PPO」，输入用 8 通道平面 + 少量标量（回合、阶段、VP、补给状态）。
- **推理**：
  - 训练/评测阶段：策略留在 Python 进程，Godot 只当环境。
  - 游戏内 PVE：导出 ONNX，用 GDExtension（onnxruntime / godot-ONNX）加载；这条路是社区件，**必须留 fallback**——模型缺失或加载失败就退回 `SimpleAI`。
  - 最稳的保底：把训练好的小 MLP 权重（几千个 float）直接烘成 GDScript 数组做前向，几十行、零依赖，够 PVE 用。
- **接口**：`AIPolicy.decide(state, side) -> Decision`。`SimpleAI` 与 `NeuralPolicy` 都实现它，`_ai_turn()` 里换实现即可。
- **LLM 那条线**：`legal_decisions()` 天然就是 function calling 的候选表，把每个候选压成一行 JSON 喂给模型，让它回下标——和你毕业论文的 LLM 兵棋训练正好共用一套动作空间。

## 7. 分期与验收

| 期 | 内容 | 验收 |
| --- | --- | --- |
| 1 | `to_dict/from_dict` + `state_hash` + 可注入 seed | 同 seed 两进程跑同一串动作，hash 逐步相同；Windows 与 Linux 结果相同 |
| 2 | `Decision` + `legal_decisions` + `SimpleAI` 改造 | 原 22 个测试全过；随机策略自对弈 200 局不崩、不卡死 |
| 3 | 无头 env（TCP+JSON+二进制观测）+ Python 壳 | 100 局随机自对弈出统计；PPO 能跑通 1e5 步 |
| 4 | listen server（ENet）+ 大厅接上（现有 `LobbyRoom` 加 `seq`/席位/连接） | 两台机器同网开局、断线重连、`hash` 一致 |
| 5 | 需要时：无头服部署 / HTTP 房间 | 异地手机能进房、回合不丢 |

## 8. 坑清单

- **浮点 MP**：现在 MP 用 float 累加。跨平台浮点不保证逐位一致，建议内部改成「半 MP 整数」（0.5 → 1），显示时再除。这是确定性最容易被忽略的一条。
- **字典遍历顺序**：Godot 的 Dictionary 保持插入序，但别依赖它做哈希；哈希前按 key 排序。
- **未播种随机**：除 `state.rng` 外再搜一遍 `randf/randi/randomize`，训练环境里一个都不能留。
- **帧/时间依赖**：规则层不能有 `await`、`Timer`、`Time.get_ticks`；现在 `GameState` 是纯的，保持住。
- **`class_name` 缓存**：headless 下新脚本的 `class_name` 未必已注册（已经踩过一次），训练入口统一 `preload`。
- **快照版本**：`schemaVersion` 进快照，训练集/回放/联机三者共用一个版本号，不兼容就明确报错。
- **重开一局要清缓存**：`_zoc_cache`、`_supply_cache`、`overrun_targets` 都得在 `reset` 时清，否则第二个 episode 会带着上一局的状态。
