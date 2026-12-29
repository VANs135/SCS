# SCS 网页版参谋部署

站长在 Node 服务运行环境配置一次。四作的 SOLO 和 PVE 玩家在移动或进击时从右下角的[作战参谋](staff-dock.md)拟案，核对内容后可点「发送研判」。INS 5.12 盟军还可从「军情研判」咨询具体军情。网页玩家无需提供密钥。打开头像、本地拟案、阶段/回合托管、编制 AI 指挥、联机对局和 AI 对手都不会自动提交军情。

INS 盟军另可用「AI 拟令」。此请求只发原令与 `interpret` 类型，最多 480 字，不提交地图、底层算子或本机密钥。服务端只转交一至两条待核对草案。客户端重新解析并显示，玩家批准后才执行。网页前端需与同版的 `staff_api.mjs` 一起发布。旧服务端无法识别此请求时仍可本地拟案。

编制命令的「研判」还会发送各编制在场且不受会师限制的数量、其中断补的数量、各任务最近直线格距和第30军先头道路判断。直线格距不表示到达时间。发送前可在参谋窗口查看摘要。新版客户端须配套新版服务端，旧服务会拒绝新增字段。

INS 续令研判还可附带原任务类型、原行动方式、地图地点名、当面已标记敌阵数、己方减损、可攻部队合计攻击力、下一轮排定的增援数，以及最多两案的监视、清障及未分派缺口数量。网页和本机都需要核对返回的行动方式是否属于当前备选。只查询战况或本地比较方案不会请求模型。

## 首次部署

1. 在 [TRAE 站点](https://docs.trae.cn/ide_deploy-artifacts) 选择现有站点的全栈应用部署流程，使用 **整个 FunctionWeb 源目录**。根目录包含 `execution-config.json`、`server.mjs`、`staff_api.mjs`、`staff-persona.json`、`staff-units.json`、`relay_lobby.mjs`、`compress.mjs`、`build.sh`、`run.sh` 和 `html/`。`build.sh` 会调用 `compress.mjs` 为 wasm/pck/js 生成 `.br` 预压缩副本，`server.mjs` 按 `Accept-Encoding` 返回，客户端不支持或副本缺失时回退原文件。单独上传 `html/` 只能运行游戏，无法提供本站参谋和联机中继。
2. 将单独为站点准备的 DeepSeek 官方 Key 放入托管平台的服务端运行时密钥或私有环境变量 `SCS_DEEPSEEK_API_KEY`。此变量由启动后的 Node 进程读取。请勿将密钥写入 Git、部署目录、`execution-config.json`、前端脚本、Godot 资源、聊天消息或公开表单。打包程序不会导入本机密钥。根目录放置 `.env` 也不会被本服务自动读取。
3. 站点默认允许 `https://37qbxvc3zs8xarxktg9.traesite.cn`。更换域名时，将 `SCS_STAFF_ORIGIN` 设为玩家打开游戏的浏览器源，包含协议和域名，省略路径。按需要调整 `SCS_STAFF_DAILY_LIMIT`。运行时变量发生变化后重启服务或重新部署。
4. 若平台无法私密注入运行时变量，请先保留本地军情功能，或使用能私密注入变量的 Node 主机并让同域的 `/api/staff` 路径指向该服务。不要将 Key 随源码或压缩包一起上传。
5. 上线前先限制站点访问范围。以盟军进入 5.12 移动或进击，点右下角参谋的「军情研判」，核对备选军情后手动发送一条简短意图。真实请求会消耗站长额度。确认网页端没有密钥框，请求仅访问同源 `/api/staff`，响应只有候选编号和简报。确认原有大厅与本地预警也可使用，再开放访问。

## 用量和失效处理

| 项目 | 默认值与行为 |
|---|---|
| 站点开关 | 未配置 `SCS_DEEPSEEK_API_KEY` 或日限额为 0 时停用。不会回退到桌面端个人密钥 |
| 每个浏览器会话 | 每分钟最多 3 次。使用站点专属的随机会话 Cookie，带 Secure、HttpOnly 和 SameSite=Strict |
| 每个 Node 进程 | 同时最多 2 次，每分钟最多 12 次，每个 UTC 自然日默认 100 次。日限额可设 1 至 10000 |
| 每次请求 | 普通军情最多 4 项，意图最多 160 字。INS 作战命令可包含最多 5 个编制和 480 字原令。可附带同一局的作品、剧本、指挥方及最多 6 条、1600 字的此前交互摘要；请求体最多 16384 字节，最多输出 384 个 token。上游等待 15 秒，无自动重试 |
| 上游调用 | 发出前扣一次额度，错误、取消和超时不退回。未通过输入校验的请求不会调用模型 |
| 关闭或轮换 | 设置日限额为 0 或移除站点密钥后重启。需要轮换时，在服务商侧撤销旧 Key，更新运行时密钥并重启 |

**费用边界**　匿名会话可以重建。进程计数不跨重启或多实例共享，扩容和冷启动会增加可用额度。这些限制不能保证全站总账单上限。公开运营前建议单独管理站点账户的预算和余额，按 [OWASP 的用量控制建议](https://api-security.owasp.org/editions/2023/en/0xa4-unrestricted-resource-consumption/) 配置可用的供应商消费限制。严格的全站日限额需要在多个实例之间共享原子计数。

**数据边界**　浏览器仅按白名单发送军情、意图和同一局上下文。服务器按请求类型分别校验。角色设定与任务提示统一取自 `data/ai/staff_persona.json`，部署时复制为 `staff-persona.json`，本机与网页端不各存一份。上下文只含作品标识、剧本编号、指挥方和此前交互摘要（每项仅事项、指挥官意图、参谋意见），不发送存档、密钥、单位编号或完整盘面；切换作品、剧本、方别或新开一局时客户端清空摘要。服务端校验上下文字段、枚举、条数和长度，超出范围直接拒绝。INS 编制命令校验编制、任务、状态及期限，回复不得增加编号或指定越界任务。INS 5.12 军情按剧本编成校验番号、地点、撤离口与事件类型。四作行军研判只允许一至三案，每案包含任务类型、部队数、首支部队的起止坐标和邻敌标记。服务端校验字段、坐标格式及数量，实际行军合法性由游戏核验。固定使用 [DeepSeek 官方接口](https://api-docs.deepseek.com/zh-cn/) 和 `deepseek-flash`。来源检查用于限制浏览器跨域调用，不能证明访客身份或局面真实性。服务不输出密钥、上游原始报错或模型推理文本。不要在托管层开启完整请求头或正文日志。

四作整方拟令使用 `objective` 请求。只接收一条原令和最多 220 字的暂停原令摘要，不携带对话历史或战场快照。仅接收模型给出的任务类型、原文目标、原文时限和协同任务列表，返回后由客户端复核。服务器和游戏需一同更新，旧服务不识别这一请求。

## 重新生成部署目录

在 SCS 仓库根目录运行。每次使用新的空导出目录，参数 `--output-dir` 指向尚不存在的目录。

```powershell
$out = Join-Path $PWD ("_工作文件\发布\SCS-Web-Staff-" + (Get-Date -Format "yyyyMMdd-HHmmss"))
$web = Join-Path $out "export"
$src = Join-Path $out "FunctionWeb"
New-Item -ItemType Directory -Path $web | Out-Null
& 'E:\godot\Godot_v4.7.2-stable_win64_console.exe' --headless --path . --export-release Web (Join-Path $web 'index.html')
node web/prepare_deploy.mjs --export-dir $web --output-dir $src
node --test tests/test_web_staff.mjs
node tests/test_web_deploy.mjs $src
```

两项 Node 测试只访问本机回环地址，使用模拟上游。部署测试还会检查静态资源、公开路由、缺少密钥时的行为和配置文件。游戏端回归见 `tests/test_ins_victory_watch.gd` 和 `tests/test_staff_context.gd`。
