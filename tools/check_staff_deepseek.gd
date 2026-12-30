extends SceneTree

## 手动联网验收。只发送固定样例及系统提示，不打印请求头、原始响应或本地配置。
const Client=preload("res://scripts/ai/deepseek_staff.gd")
const Goal=preload("res://scripts/ai/staff_goal.gd")
const CASES:={
	"field":["rostov-41","2.3","axis","南翼别冒进，抽点人把后路看好，主力继续往前压"],
	"free":["rostov-41","2.3","axis","大肥鱼，斯大林诺这边，交给第一山地师和198步接防。十三、十四装把眼前这股苏军围起来，收口后吃掉他们。十六装直奔罗斯托夫。"],
	"free_afb":["autumn-for-barbarossa","5.0","axis","维捷布斯克，让七装跟二十装一起拿下来，得手以后继续往斯摩棱斯克走。奥尔沙那边交给十摩去接防。"],
	"slang":["rostov-41","2.3","axis","1GEB师去顶班斯大林诺，13装、14装兜住当面苏军然后全歼"],
	"geb":["rostov-41","2.3","axis","1GEB师\\步兵师接防斯大林诺，装甲部队合围各部前方苏军然后歼灭"],
	"ros":["rostov-41","2.1","axis","13装、14装合围前方敌军，16装往斯大林诺方向挺进，维京师清理9.10附近敌军"],
	"river":["rostov-41","2.1","axis","你在本回合对米乌斯河方向合围敌军，斯大林诺方向挺进就行"],
	"handoff":["rostov-41","2.1","axis","13装、14装合围当面敌军，完成合围后留下步兵监视，装甲部队立即向罗斯托夫推进。如果补给线受到威胁，优先恢复交通。"],
	"afb":["autumn-for-barbarossa","5.0","axis","7装、20装夺取维捷布斯克，得手后向斯摩棱斯克挺进，10摩向奥尔沙推进"],
	"fj":["fallschirmjaeger","5.1","allied","GpKil夺取穆尔代克铁路桥，随后向多德雷赫特桥挺进"],
	"ins":["it-never-snows","5.12","german","18伞团清理E4.14附近敌军，完成后向埃因霍温挺进"]
}

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var args:=OS.get_cmdline_user_args()
	if args.size()!=2 or args[0]!="--live" or not CASES.has(args[1]):
		print("Skipped. Opt in with -- --live and one case name.")
		quit(0)
		return
	var client:=Client.new()
	if not client.store.has_saved():
		print("No locally saved key available")
		quit(2)
		return
	var item: Array=CASES[args[1]]
	var http:=HTTPRequest.new()
	root.add_child(http)
	var field:=args[1]=="field"
	var events:=[{"kind":"objective","previous":""}] if field else [{"kind":"axes"}]
	var err:=client.send(http,"",item[3],events)
	if err!="":
		print("Cannot start request: ",err)
		quit(2)
		return
	var response: Array=await http.request_completed
	var reply:=client.receive(response[0],response[1],response[3],events)
	print(args[1]," HTTP ",response[1]," transport ",response[0])
	if not reply.has("objective" if field else "axes"):
		print("Rejected: ",reply.get("error","invalid"))
		quit(3)
		return
	var s:=GameState.new()
	if not s.load_work(item[0],item[1],1944):
		quit(4)
		return
	s.setup_auto_all()
	s.setup_active=false
	s.active_side=item[2]
	s.phase=GameState.Phase.MOVEMENT
	s.begin_phase()
	if field:
		var expected:=Client.Intent.local(s,item[3],null)
		var result:=Client.Intent.compile_order(s,item[3],reply.objective,null)
		var passed:=result.has("goal") and result==expected and Goal.new().start(s,result)
		print("PASS  matched field assignments and approval" if passed else "FAIL  field order ",reply.objective.action," ",reply.objective.tasks)
		s.bridges_mod=null
		s.airdrop_mod=null
		quit(0 if passed else 5)
		return
	var local:=Goal.draft(s,item[3])
	var remote:=Goal.Mission.split_order(s,item[3],reply.axes)
	print("actions ",reply.axes.orders.map(func(o):return o.action))
	var ok:=remote.has("goal") and remote==local and Goal.new().start(s,remote)
	if args[1] in ["free","free_afb"]:
		var standard:=Goal.draft(s,"1GEB师、198步接防斯大林诺，13装、14装合围前方敌军然后歼灭，16装向罗斯托夫推进" if args[1]=="free" else "7装、20装夺取维捷布斯克，得手后向斯摩棱斯克挺进，10摩接防奥尔沙")
		var semantics:=func(a):return [a.groups,a.action,a.points,a.get("reduce",false),a.get("follow",{}).get("action","")]
		ok=remote.has("goal") and standard.has("goal") and remote.goal==standard.goal and remote.expires==standard.expires \
			and remote.intent.axes.map(semantics)==standard.intent.axes.map(semantics) and Goal.new().start(s,remote)
		print("clause spans ",reply.axes.orders.map(func(o):return [item[3].find(o.text),o.text.length()])," identical plan ",remote==local)
	if args[1]=="slang":
		var expected:=Goal.draft(s,"1GEB师接防斯大林诺，13装、14装合围当面苏军然后全歼")
		ok=remote.has("goal") and remote.goal==expected.goal and remote.intent.axes.size()==2 and remote.intent.axes[0].action=="relieve" \
			and remote.intent.axes[1].action=="encircle" and remote.intent.axes[1].get("reduce",false) and Goal.new().start(s,remote)
		print("verb spans ",reply.axes.orders.map(func(o):return [item[3].find(o.get("verb","")),o.get("verb","").length(),item[3].find(o.text),o.text.length()]))
	print("PASS  matched local assignments and approval checks" if ok else "FAIL  local validation")
	if not ok:
		print("local=",local.has("goal")," remote=",remote.has("goal"))
	s.bridges_mod=null
	s.airdrop_mod=null
	quit(0 if ok else 5)
