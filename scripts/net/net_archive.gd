extends RefCounted

## 联机 PVP / 多人 PVE 存档：只保存对局局面，不保存玩家账号、席位归属、
## 邀请凭证或房间号；读档时按当前房间重新分配席位与 AI 方，换一批玩家续玩。
const Session = preload("res://scripts/net/match_session.gd")
const Manifest = preload("res://scripts/net/content_manifest.gd")
const VERSION := 1
const MAX_BYTES := 32 * 1024 * 1024
var prefix := "user://scs-net-"


static func _digest(data: PackedByteArray) -> PackedByteArray:
	var hash_ctx := HashingContext.new()
	hash_ctx.start(HashingContext.HASH_SHA256)
	hash_ctx.update(data)
	return hash_ctx.finish()


static func _shape_dict(reference: Dictionary, saved: Dictionary) -> bool:
	for key in reference:
		if not saved.has(key) or typeof(saved[key]) != typeof(reference[key]):
			return false
	return true


## 从会话快照剥离与玩家/房间耦合的字段：席位、AI 方、房间号、序号、回执、
## 阶段锁、插入态、待选描述、AI 上一手报告。保留盘面、战斗/待选底账与随机流。
static func strip_snapshot(snapshot: Dictionary) -> Dictionary:
	var snap: Dictionary = snapshot.duplicate(true)
	for key in ["seats", "aiSides", "matchId", "receipts", "phaseLocks", "phaseLockKey",
			"interrupt", "aiReport", "aiReportSeq"]:
		snap.erase(key)
	snap["decision"] = {}
	snap["decisionCounter"] = 0
	snap["seq"] = 0
	# 算子上的“谁最后动过”花色属于原局玩家席位，不带进新房间。
	var state_data = snap.get("state", {})
	if state_data is Dictionary:
		var units = (state_data as Dictionary).get("unit_state", {})
		if units is Dictionary:
			for raw_uid in (units as Dictionary).keys():
				var st = (units as Dictionary)[raw_uid]
				if st is Dictionary:
					(st as Dictionary).erase("mover_suit")
	return snap


## 读档时把当前房间的玩家席位与 AI 代打配置装回干净快照，重开新局序号。
static func prepare_snapshot(saved_snapshot: Dictionary, seats: Dictionary,
		ai_sides: Dictionary, match_id: String) -> Dictionary:
	if not saved_snapshot is Dictionary or (saved_snapshot as Dictionary).is_empty():
		return {"ok": false, "error": "联机存档内容为空"}
	if match_id == "":
		return {"ok": false, "error": "新对局编号为空"}
	var clean_seats := {}
	for raw_seat in seats.keys():
		var seat := str(raw_seat)
		var side := str(seats[raw_seat])
		if seat == "" or side == "":
			return {"ok": false, "error": "席位配置不完整"}
		clean_seats[seat] = side
	if clean_seats.is_empty():
		return {"ok": false, "error": "没有可用的玩家席位"}
	var clean_ai := {}
	for raw_side in ai_sides.keys():
		var ai_side := str(raw_side)
		var difficulty := str(ai_sides[raw_side])
		if ai_side == "" or difficulty == "":
			return {"ok": false, "error": "AI 方配置不完整"}
		clean_ai[ai_side] = difficulty
	for raw_side in clean_seats.values():
		if clean_ai.has(str(raw_side)):
			return {"ok": false, "error": "同一方不能既有人类席位又由 AI 代打"}
	var snap: Dictionary = saved_snapshot.duplicate(true)
	snap["matchId"] = match_id
	snap["seats"] = clean_seats
	snap["aiSides"] = clean_ai
	snap["seq"] = 0
	snap["decision"] = {}
	snap["decisionCounter"] = 0
	snap["receipts"] = {}
	snap["phaseLocks"] = {}
	snap["phaseLockKey"] = ""
	snap["interrupt"] = {}
	snap["aiReport"] = ""
	snap["aiReportSeq"] = -1
	return {"ok": true, "snapshot": snap}


## 恢复后校验：作品的每一方都必须由当前玩家席位或 AI 方接管。
static func sides_covered(session, seats: Dictionary, ai_sides: Dictionary) -> Dictionary:
	var sides: Array = session.state.profile.side_ids()
	var covered := {}
	for raw_seat in seats.keys():
		covered[str(seats[raw_seat])] = true
	for raw_side in ai_sides.keys():
		covered[str(raw_side)] = true
	for raw_side in sides:
		var side := str(raw_side)
		if not covered.has(side):
			return {"ok": false, "error": "当前房间缺少该方玩家或 AI：%s" % side}
	for raw_side in covered.keys():
		if not sides.has(str(raw_side)):
			return {"ok": false, "error": "存档包含本作品不存在的阵营：%s" % str(raw_side)}
	return {"ok": true}


func path_for(wid: String, sid: String) -> String:
	return prefix + (wid + "|" + sid).sha256_text().left(24) + ".dat"


func exists(wid: String, sid: String) -> bool:
	if wid == "" or sid == "":
		return false
	var path := path_for(wid, sid)
	return FileAccess.file_exists(path) or FileAccess.file_exists(path + ".bak")


## 主菜单「读取存档」列表用：只解记录头，不重建盘面/校验清单；完整校验仍走 load_game。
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
	var snap = data.get("snapshot", {})
	if not snap is Dictionary:
		return {}
	var saved_at := int(data.get("savedAt", 0))
	if saved_at <= 0:
		saved_at = int(FileAccess.get_modified_time(used))
	return {
		"kind": "net", "work": wid, "scenario": sid,
		"turn": int(data.get("turn", 0)),
		"activeSide": str(data.get("activeSide", "")),
		"phase": int(data.get("phase", -1)),
		"savedAt": saved_at,
		"backup": used.ends_with(".bak"),
	}


static func _read(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null or f.get_length() <= 32 or f.get_length() > MAX_BYTES + 32:
		return {}
	var digest := f.get_buffer(32)
	var data := f.get_buffer(f.get_length() - 32)
	if _digest(data) != digest:
		return {}
	var record = bytes_to_var(data)
	return record if record is Dictionary else {}


func _cleanup_tmp(path: String) -> void:
	if FileAccess.file_exists(path + ".tmp"):
		DirAccess.remove_absolute(path + ".tmp")


## 从房主权威会话保存当前对局；成功返回空串，失败返回可展示原因。
func save_host(session) -> String:
	if session == null or session.state == null:
		return "当前没有可保存的联机对局。"
	var wid := str(session.work_id)
	var sid := str(session.scenario_id)
	if wid == "" or sid == "":
		wid = str(session.state.profile.work_id) if session.state.profile != null else wid
		sid = str(session.state.scenario.get("scenarioId", sid))
	if wid == "" or sid == "":
		return "当前对局缺少作品或剧本信息。"
	if bool(session.state.game_over):
		return "对局已结束，无需存档。"
	var snap := strip_snapshot(session.snapshot())
	var record := {
		"version": VERSION,
		"work": wid,
		"scenario": sid,
		"manifest": Manifest.build(wid, sid).digest,
		"savedAt": int(Time.get_unix_time_from_system()),
		"turn": int(session.state.turn),
		"phase": int(session.state.phase),
		"activeSide": str(session.state.active_side),
		"snapshot": snap,
	}
	var path := path_for(wid, sid)
	var data := var_to_bytes(record)
	if data.is_empty() or data.size() > MAX_BYTES:
		return "存档过大，未覆盖原档。"
	var f := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if f == null:
		return "无法写入本机联机存档，请检查可用空间。"
	f.store_buffer(_digest(data))
	f.store_buffer(data)
	f.close()
	if _read(path + ".tmp").is_empty():
		_cleanup_tmp(path)
		return "联机存档校验失败，已保留原档。"
	if FileAccess.file_exists(path) and not _read(path).is_empty():
		if DirAccess.rename_absolute(path, path + ".bak") != OK:
			_cleanup_tmp(path)
			return "无法备份原联机档，保存未完成。"
	if DirAccess.rename_absolute(path + ".tmp", path) != OK:
		_cleanup_tmp(path)
		return "联机存档未完成，请检查本机存储。"
	return ""


func load_game(wid: String, sid: String) -> Dictionary:
	if wid == "" or sid == "":
		return {"error": "缺少作品或剧本信息。"}
	var path := path_for(wid, sid)
	var data := _read(path)
	var backup := data.is_empty()
	if backup:
		data = _read(path + ".bak")
	if data.is_empty():
		return {"error": "没有可读取的联机存档。"}
	var result := validate_record(data, wid, sid)
	result["backup"] = backup
	return result


static func validate_record(data: Dictionary, wid: String, sid: String) -> Dictionary:
	var invalid := {"error": "联机存档内容不完整或版本不匹配，无法读取。"}
	if not data.get("version") is int or int(data.version) != VERSION \
			or not data.get("work") is String or str(data.work) != wid \
			or not data.get("scenario") is String or str(data.scenario) != sid \
			or not data.get("manifest") is String or not data.get("snapshot") is Dictionary:
		return invalid
	var snap: Dictionary = data.snapshot
	if not snap.get("workId") is String or str(snap.workId) != wid \
			or not snap.get("scenarioId") is String or str(snap.scenarioId) != sid:
		return invalid
	if snap.has("seats") or snap.has("aiSides") or snap.has("matchId") \
			or snap.has("receipts") or snap.has("phaseLocks") or snap.has("phaseLockKey") \
			or snap.has("interrupt") or snap.has("aiReport") or snap.has("aiReportSeq"):
		return invalid
	if int(snap.get("seq", -1)) != 0 or int(snap.get("decisionCounter", -1)) != 0:
		return invalid
	var snap_decision = snap.get("decision", null)
	if not snap_decision is Dictionary or not (snap_decision as Dictionary).is_empty():
		return invalid
	var state_data = snap.get("state", null)
	if not state_data is Dictionary:
		return invalid
	var st: Dictionary = state_data
	if not st.get("active_side") is String or not st.get("turn") is int \
			or not st.get("phase") is int or not st.get("rng") is Dictionary \
			or not st.get("unit_state") is Dictionary or not st.get("setup") is Dictionary \
			or bool(st.get("game_over", true)) or not str(snap.get("seedValue", "")).is_valid_int():
		return invalid
	for key in ["rng", "air", "initiative", "weather", "ammo"]:
		var pair = st.rng.get(key)
		if not pair is Array or (pair as Array).size() != 2 \
				or not (pair as Array).all(func(v): return str(v).is_valid_int()):
			return invalid
	if Manifest.build(wid, sid).digest != str(data.manifest):
		return {"error": "作品数据或规则版本与存档不符，无法读取。"}
	var s := GameState.new()
	if not s.load_work(wid, sid, int(str(snap.seedValue))):
		return invalid
	var session := Session.new()
	session.state = s
	if not _shape_dict(session._capture_state(), st):
		return invalid
	if not data.get("turn") is int or int(data.turn) != int(st.turn) \
			or not data.get("phase") is int or int(data.phase) != int(st.phase) \
			or str(data.get("activeSide", "")) != str(st.active_side):
		return invalid
	return {"snapshot": snap, "work": wid, "scenario": sid,
		"manifest": str(data.manifest), "savedAt": int(data.get("savedAt", 0)),
		"turn": int(st.turn), "phase": int(st.phase),
		"activeSide": str(st.active_side)}
