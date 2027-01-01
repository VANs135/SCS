extends RefCounted

## 单机续局只借用裁判的盘面序列化，不创建联机房间，不保存模型会话或控制器实例。
const Session = preload("res://scripts/net/match_session.gd")
const Manifest = preload("res://scripts/net/content_manifest.gd")
const Goal = preload("res://scripts/ai/staff_goal.gd")
const Campaign = preload("res://scripts/ai/staff_campaign.gd")
const VERSION := 1
const MAX_BYTES := 32*1024*1024
const GOAL_FIELDS := ["job","title","side","remaining","progress","until_phase","expires","started_phase","_best","_last_gain","_turn"]
const TASK_FIELDS := ["course","cursor","blocked","spec","points","guards","original","waiting","holding","cleared","contacted","attempts","phase","status"]
const COMMAND_FIELDS := ["orders","pending","notes","_alerts"]
const EXTRA := ["all_log_lines","boundary_stranded","drop_marker","airdrop_any_zone_ids","air_schedule","_air_phase_skip","last_reinforcement","reinforcement_seq","setup_total_units"]
var prefix := "user://scs-campaign-"


static func _fields(source, keys: Array) -> Dictionary:
	var out := {}
	for k in keys:
		out[k]=source.get(k)
	return out.duplicate(true)


static func _assign(target, data: Dictionary, keys: Array) -> void:
	for k in keys:
		target.set(k,data[k])


static func _shape(target, data, keys: Array) -> bool:
	if not data is Dictionary:
		return false
	for k in keys:
		if not data.has(k) or typeof(data[k])!=typeof(target.get(k)):
			return false
	return true


static func _goal(goal: Goal) -> Dictionary:
	if goal==null:
		return {}
	var saved := _fields(goal,GOAL_FIELDS)
	saved.watch=goal.watch.duplicate(true)
	saved.question=goal.question.duplicate(true)
	saved.orders=_fields(goal.orders,COMMAND_FIELDS)
	saved.mission={}
	if goal.mission!=null:
		saved.mission=_fields(goal.mission,TASK_FIELDS)
		saved.mission.course.erase("board")
	return saved


static func _commands_ok(commands: Dictionary) -> bool:
	for fid in commands.orders.keys()+commands.pending.keys():
		if not Campaign.NAMES.has(fid):
			return false
		var stack = commands.orders.get(fid,[])
		if not stack is Array or (commands.orders.has(fid) and stack.is_empty()):
			return false
		var items: Array=stack.duplicate()
		if commands.pending.has(fid):
			items.append(commands.pending[fid])
		for o in items:
			if not o is Dictionary or o.get("fid")!=fid or not o.get("tasks") is Array or o.tasks.is_empty() \
					or not o.get("first") is int or o.first<0 or o.first>=o.tasks.size() or not Campaign.STYLES.has(o.get("posture")) \
					or not o.get("expires") is int or not o.get("duration") is int or not o.get("hold") is bool \
					or not o.tasks.all(func(t):return t is Dictionary and t.has("code") and t.has("label")):
				return false
	return true


static func unpack_goal(s: GameState, saved: Dictionary) -> Goal:
	if saved.is_empty():
		return null
	var g := Goal.new()
	if not _shape(g,saved,GOAL_FIELDS) or saved.side!=s.active_side or saved._turn!=s.turn \
			or (saved.until_phase and saved.started_phase!=s.phase_key()) or (saved.expires>=0 and saved.expires<s.turn) \
			or not _shape(g.orders,saved.get("orders"),COMMAND_FIELDS) or not saved.get("mission") is Dictionary:
		return null
	if not _commands_ok(saved.orders):
		return null
	_assign(g,saved,GOAL_FIELDS)
	if not saved.get("watch",{}) is Dictionary or not saved.get("question",{}) is Dictionary:
		return null
	g.watch=saved.get("watch",{}).duplicate(true)
	if not Goal.Mission.Reaction.valid(s,g.watch):return null
	g.question=saved.get("question",{}).duplicate(true)
	if not g.question.is_empty():
		if g.question.get("kind") not in ["route","stall","supply","weak","lost","bridge","flank"]:
			return null
		for field in ["key","text","hex","fid"]:
			if not g.question.get(field) is String:
				return null
		if g.question.hex!="" and not s.hexes.has(g.question.hex):
			return null
		if g.question.fid!="" and not saved.orders.orders.has(g.question.fid):
			return null
	_assign(g.orders,saved.orders,COMMAND_FIELDS)
	if saved.mission.is_empty():
		return g if g.job.is_empty() and g.orders.has_commands() and g.side=="allied" and s.profile.work_id=="it-never-snows" else null
	g.mission=Goal.Mission.new()
	if not _shape(g.mission,saved.mission,TASK_FIELDS) or g.job.get("side")!=s.active_side or not g.job.get("points") is Array:
		return null
	_assign(g.mission,saved.mission,TASK_FIELDS)
	var m := g.mission
	if m.points!=g.job.points or not m.points.all(func(h):return s.hexes.has(h)) or not m.spec.get("tasks") is Array:
		return null
	if not Goal.Mission.Field.valid(s,m.spec) or (m.spec.has("push") and g.job.points!=[m.spec.push.hex]):return null
	if m.spec.has("axes") or g.job.verb=="分进":
		if not m.spec.get("axes") is Array or m.spec.tasks!=["axes"] or g.job.verb!="分进" or not Goal.Mission.Axes.valid_assignment(s,g.job,m.spec.axes):
			return null
	if m.spec.has("post") and (not m.spec.post is Dictionary or not s.unit_state.has(m.spec.post.get("uid")) \
			or s.unit_side(m.spec.post.uid)!=g.side or not s.hexes.has(m.spec.post.get("hex"))):
		return null
	if m.spec.has("priority") and not Goal.Mission.Courses.Strategy.LABELS.has(m.spec.priority):return null
	for key in ["flank_post","pin_post"]:
		if not m.spec.has(key):continue
		var cover=m.spec[key]
		if not cover is Dictionary or not s.unit_state.has(cover.get("uid")) or s.unit_side(cover.uid)!=g.side \
				or not s.hexes.has(cover.get("hex")) or not cover.get("turn") is int or m.spec.has("axes"):return null
	if m.spec.has("reserve_post"):
		var post=m.spec.reserve_post
		if not post is Dictionary or not s.unit_state.has(post.get("uid")) or s.unit_side(post.uid)!=g.side \
				or not s.hexes.has(post.get("hex")) or not post.get("turn") is int or not post.get("phase") is int:
			return null
	if not m.course.is_empty():
		var c := m.course
		if not c.get("rows") is Array or c.rows.size() not in [1,2] or m.cursor<0 or m.cursor>c.rows.size() \
				or not Goal.Mission.Courses.TITLES.has(c.get("style")) or not c.get("target") is Dictionary:
			return null
		if not c.get("facts") is Dictionary or not c.get("turn") is int or not c.get("phase") is int:
			return null
		if c.style=="pin" and (c.rows.size()!=2 or not c.get("pin") is Dictionary or not s.hexes.has(c.pin.get("hex")) \
				or not c.pin.get("denied") is int or c.pin.denied<1 or c.pin.denied>19 or not c.target.is_empty()):return null
		for row in c.rows:
			if not row is Dictionary or not s.unit_state.has(row.get("uid")) or s.unit_side(row.uid)!=g.side \
					or not s.hexes.has(row.get("to")) or not s.hexes.has(row.get("origin")) or not row.get("path") is Array:
				return null
		c.board=s.get_instance_id()
	return g


static func orders_text(orders: Dictionary, pending: Dictionary) -> String:
	var lines := []
	for fid in orders:
		for i in range(orders[fid].size()-1,-1,-1):
			var order: Dictionary=orders[fid][i]
			var current: bool = i==orders[fid].size()-1
			var status := "执行中　" if current else "待恢复　"
			if current and order.get("watch",{}).has("shown"):
				status="待决请示　"
			lines.append(status+Campaign.describe({"directives":{fid:order}}))
	if not pending.is_empty():
		lines.append("预约　"+Campaign.describe({"directives":pending}))
	return "\n".join(lines)


static func blocked(app) -> String:
	var s: GameState = app.state
	if app._is_net() or app.game_mode not in ["PVE","SOLO"] or app.local_side!="" or s.setup_active or s.game_over or s.dz_active:
		return "仅可在本机对局完成初始部署后保存。"
	if app._viewer_side()!=s.active_side or app._staff_waiting_enemy or (app._ai_running and not app._staff_auto_running):
		return "请在本方接手后保存。"
	if app._staff_auto_running:
		var start: Array=app._staff_auto_origin
		if app._staff_auto_side!=s.active_side or (app._staff_auto_mode=="phase" and start!=[s.turn,s.phase,s.active_side]) \
				or (app._staff_auto_mode=="turn" and start[0]!=s.turn):
			return "正在交还指挥，请稍后保存。"
	var goal: Goal=app._staff_goal if app._staff_goal!=null else app.staff_dock._paused
	if goal!=null and (goal.side!=s.active_side or goal._turn!=s.turn or (goal.until_phase and goal.started_phase!=s.phase_key()) \
			or (goal.expires>=0 and s.turn>goal.expires)):
		return "任务正处于交接点，请稍后保存。"
	if app._marching or app._air_mode or app._eng_mode or app._panel_blocked() or app._cstage!="" \
			or app.mode not in ["normal","move"] or app.entry_pick_open or app._selected_move_unfinished() \
			or not app._pending_choice.is_empty() or not s.bridge_pending().is_empty() or not s.retreat_loss_pending.is_empty() \
			or not s._retreat_resolution.is_empty() or not s._advance_resolution.is_empty() or not s.retreat_path_pending.is_empty() \
			or not s.overstack_pending.is_empty() or not app._staff_auto_air_pending().is_empty() or not app._staff_phase_available(s.phase):
		return "请先完成当前移动、选择或战果结算，再保存。"
	return ""


static func capture(app) -> Dictionary:
	var s: GameState = app.state
	var session := Session.new()
	session.state=s
	var dock = app.staff_dock
	var goal: Goal = app._staff_goal if app._staff_goal!=null else dock._paused
	var mode: String=app._staff_auto_mode if app._staff_auto_running and goal==null else ""
	var groups := {}
	for side in app._formation_ai:
		groups[side]=app._formation_ai[side].keys().filter(func(fid):return side!="allied" or not app._commanded.has(fid))
		if groups[side].is_empty():
			groups.erase(side)
	var wid := str(s.profile.work_id)
	var sid := str(s.scenario.get("scenarioId",app.scenario_id))
	return {"version":VERSION,"work":wid,"scenario":sid,"mode":app.game_mode,"player":app.player_side,
		"side":s.active_side,"difficulty":app.ai_difficulty,"manifest":Manifest.build(wid,sid).digest,
		"state":session._capture_state(),"extra":_fields(s,EXTRA),"split":app._air_split_closed.duplicate(true),
		"staff":{"scope":mode,"limits":dock.limits.duplicate(),"paused":dock._paused!=null,"goal":_goal(goal),"campaign":_fields(app.campaign,COMMAND_FIELDS),"missions":dock.missions.duplicate(true),
			"receipts":dock._receipts.duplicate(true),"groups":groups}}


func path_for(wid: String, sid: String) -> String:
	return prefix+(wid+"|"+sid).sha256_text().left(24)+".dat"


func exists(wid: String, sid: String) -> bool:
	var path := path_for(wid,sid)
	return FileAccess.file_exists(path) or FileAccess.file_exists(path+".bak")


## 主菜单「读取存档」列表用：只解出记录头（作品/剧本/模式/回合），不重建盘面；
## 完整性校验和载入仍走 load_game。主档损坏时退回 .bak。
func info(wid: String, sid: String) -> Dictionary:
	if wid == "" or sid == "":
		return {}
	var path := path_for(wid, sid)
	var data := _read(path)
	var used := path
	if data.is_empty():
		data = _read(path + ".bak")
		used = path + ".bak"
	if data.is_empty():
		return {}
	if not data.get("work") is String or str(data.work) != wid \
			or not data.get("scenario") is String or str(data.scenario) != sid:
		return {}
	var snap = data.get("state", {})
	if not snap is Dictionary:
		return {}
	var st: Dictionary = snap
	return {
		"kind": "local", "work": wid, "scenario": sid,
		"mode": str(data.get("mode", "")),
		"player": str(data.get("player", "")),
		"difficulty": str(data.get("difficulty", "")),
		"turn": int(st.get("turn", 0)),
		"activeSide": str(st.get("active_side", "")),
		"phase": int(st.get("phase", -1)),
		"savedAt": int(FileAccess.get_modified_time(used)),
		"backup": used.ends_with(".bak"),
	}


static func _read(path: String) -> Dictionary:
	var f := FileAccess.open(path,FileAccess.READ)
	if f==null or f.get_length()<=32 or f.get_length()>MAX_BYTES+32:
		return {}
	var digest := f.get_buffer(32)
	var data := f.get_buffer(f.get_length()-32)
	if _digest(data)!=digest:
		return {}
	var record = bytes_to_var(data)
	return record if record is Dictionary else {}


static func _digest(data: PackedByteArray) -> PackedByteArray:
	var hash_ctx := HashingContext.new()
	hash_ctx.start(HashingContext.HASH_SHA256)
	hash_ctx.update(data)
	return hash_ctx.finish()


func save(app) -> String:
	var why := blocked(app)
	if not why.is_empty():
		return why
	var record := capture(app)
	var path := path_for(record.work,record.scenario)
	var data := var_to_bytes(record)
	if data.is_empty() or data.size()>MAX_BYTES:
		return "存档过大，未覆盖原档。"
	var f := FileAccess.open(path+".tmp",FileAccess.WRITE)
	if f==null:
		return "无法写入本机存档，请检查可用空间。"
	f.store_buffer(_digest(data))
	f.store_buffer(data)
	f.close()
	if _read(path+".tmp").is_empty():
		return "存档校验失败，已保留原档。"
	if FileAccess.file_exists(path) and not _read(path).is_empty():
		if DirAccess.rename_absolute(path,path+".bak")!=OK:
			return "无法备份原档，保存未完成。"
	if DirAccess.rename_absolute(path+".tmp",path)!=OK:
		return "保存未完成，请检查本机存储。"
	return ""


func load_game(wid: String, sid: String) -> Dictionary:
	var path := path_for(wid,sid)
	var data := _read(path)
	var backup := data.is_empty()
	if backup:
		data=_read(path+".bak")
	var result := restore(data,wid,sid)
	result.backup=backup
	return result


static func restore(data: Dictionary, wid: String, sid: String) -> Dictionary:
	var invalid := {"error":"存档内容不完整或版本不匹配，未启动对局。"}
	if not data.get("version") is int or data.version!=VERSION or not data.get("work") is String or data.work!=wid \
			or not data.get("scenario") is String or data.scenario!=sid \
			or data.get("mode") not in ["SOLO","PVE"] or not data.get("difficulty") is String \
			or not data.get("state") is Dictionary or not data.get("staff") is Dictionary or not data.get("split") is Dictionary:
		return invalid
	var snap: Dictionary=data.state
	if not data.get("side") is String or not data.get("player") is String or not snap.get("active_side") is String \
			or data.side!=snap.active_side or (data.mode=="PVE" and data.player!=data.side) \
			or not snap.get("rng") is Dictionary or not snap.get("unit_state") is Dictionary or not snap.get("setup") is Dictionary \
			or snap.setup.get("active",true) or snap.get("game_over",true) or not str(snap.get("seedValue","")).is_valid_int():
		return invalid
	for key in ["rng","air","initiative","weather","ammo"]:
		var pair = snap.rng.get(key)
		if not pair is Array or pair.size()!=2 or not pair.all(func(v):return str(v).is_valid_int()):
			return invalid
	if Manifest.build(wid,sid).digest!=data.get("manifest"):
		return {"error":"作品数据或规则版本与存档不符，已保留原档。"}
	var s := GameState.new()
	if not s.load_work(wid,sid,int(snap.seedValue)) or data.get("player") not in s.profile.side_ids() or data.side not in s.profile.side_ids() \
			or not _shape(s,data.get("extra"),EXTRA) or not snap.get("phase") is int or not snap.get("turn") is int:
		return invalid
	var session := Session.new()
	session.state=s
	if not _shape_dict(session._capture_state(),snap):
		return invalid
	session._restore({"state":snap})
	_assign(s,data.extra,EXTRA)
	s.lock_undo()
	s.invalidate_zoc()
	var staff: Dictionary=data.staff
	for key in ["missions","groups","receipts","goal","campaign"]:
		if not staff.get(key) is Dictionary:
			return invalid
	if not _shape(Campaign.new(),staff.campaign,COMMAND_FIELDS) or not _commands_ok(staff.campaign) \
			or staff.get("scope") not in ["","phase","turn"] \
			or not staff.get("paused") is bool or (staff.scope!="" and not staff.goal.is_empty()):
		return invalid
	for side in staff.missions.keys()+staff.groups.keys()+staff.receipts.keys():
		if side not in s.profile.side_ids() or (data.mode=="PVE" and side!=data.player):
			return invalid
	for side in staff.groups:
		if not staff.groups[side] is Array or not s.profile.has_method("ai_formations"):
			return invalid
		var available: Array=s.profile.ai_formations(s,side).map(func(group):return group.id)
		if not staff.groups[side].all(func(fid):return fid in available):
			return invalid
	for side in staff.missions:
		if not staff.missions[side] is Dictionary:
			return invalid
		var m: Dictionary=staff.missions[side]
		if m.get("side")!=side or not m.get("ids") is Array or not m.get("points") is Array or not m.get("last") is Array \
				or not m.ids.all(func(u):return s.unit_defs.has(u) and s.unit_side(u)==side) \
				or not m.points.all(func(h):return s.hexes.has(h)):
			return invalid
	if not staff.campaign.orders.is_empty() or not staff.campaign.pending.is_empty():
		if wid!="it-never-snows" or (data.mode=="PVE" and data.player!="allied"):
			return invalid
	var limits = staff.get("limits",{})
	if not limits is Dictionary:
		return invalid
	for side in limits:
		if side not in s.profile.side_ids() or limits[side] not in [0,1,2]:
			return invalid
		if limits[side]==0 and (staff.groups.has(side) or staff.missions.has(side) or (side=="allied" and (
				not staff.campaign.orders.is_empty() or not staff.campaign.pending.is_empty()))):
			return invalid
	if limits.get(data.side,2)<2 and (not staff.goal.is_empty() or staff.scope!=""):
		return invalid
	var goal := unpack_goal(s,staff.goal)
	if not staff.goal.is_empty() and (goal==null or staff.missions.has(data.side) or (data.side=="allied" and (
			not staff.campaign.orders.is_empty() or not staff.campaign.pending.is_empty()))):
		return invalid
	return {"state":s,"mode":data.mode,"player":data.player,"difficulty":data.difficulty,"split":data.split,"staff":staff,"goal":goal}


static func _shape_dict(reference: Dictionary, saved: Dictionary) -> bool:
	for key in reference:
		if not saved.has(key) or typeof(saved[key])!=typeof(reference[key]):
			return false
	return true
