class_name NetLobbyService
extends RefCounted

## M3 大厅的房间账本：只管房间、席位、准备与开局编号，不碰棋局规则。
##
## 口径按《SCS联机方案》6.1 与 2.2：
##   - roomId 长期唯一；roomCode 只给玩家找房，六位、保留前导零；
##   - 公开房才进列表；私房凭邀请，列表里不出现房名/房号；
##   - 空席只接受第一个申请人，后到者明确拒绝；
##   - 配置或席位变化 roomRev +1，双方准备清空；同版同 rev 双准备才开局；
##   - 开局只分配一次 matchId，重复点击返回同一次结果。
##
## 时间只用于房间过期与在线标记，不推进回合。

const Proto = preload("res://scripts/net/protocol.gd")
const MatchLeaseScript = preload("res://scripts/net/match_lease.gd")
const NetCaps = preload("res://scripts/net/net_caps.gd")
const ProcessAlive = preload("res://scripts/net/process_alive.gd")

const ST_WAITING := "waiting"
const ST_PLAYING := "playing"
const ST_CLOSED := "closed"

var rooms := {}            # roomId -> Dictionary
var by_code := {}          # code -> roomId
var seq := 0
var now_fn: Callable = Callable()
var is_pid_alive_fn: Callable = Callable()
var restart_fn: Callable = Callable()


func _init() -> void:
	now_fn = func(): return int(Time.get_unix_time_from_system())


func _now() -> int:
	return int(now_fn.call()) if now_fn.is_valid() else int(Time.get_unix_time_from_system())


## 建房。侧别由房主先选；对手执另一方。公开房 default false（仅邀请）。
## max_per_side 每方席位数（1＝旧 1V1 两席，最多 4＝4V4 多人同方）；
## ai_sides = {side: 难度}：该方由裁判 AI 代打（联机 PVE），不占人类席位。
func create_room(player: String, work_id: String, scenario_id: String,
		content_digest: String, side: String, room_name: String,
		public_room: bool = false, seed_value: int = 0,
		max_per_side: int = 1, ai_sides: Dictionary = {}) -> Dictionary:
	if player.strip_edges() == "":
		return _fail("BAD_PLAYER", "玩家标识为空")
	if work_id == "" or scenario_id == "":
		return _fail("BAD_WORK", "作品或剧本为空")
	var gate: Dictionary = NetCaps.scenario_gate(work_id, scenario_id)
	if not bool(gate.get("ok", false)):
		return _fail(Proto.ERR_UNSUPPORTED, str(gate.get("reason", "本剧本未开放联机")))
	var work_sides := _work_sides(work_id)
	if not work_sides.is_empty() and not work_sides.has(side):
		return _fail("BAD_SIDE", "阵营不合法")
	if side != "axis" and side != "soviet" and side != "allied" and side != "german":
		return _fail("BAD_SIDE", "阵营不合法")
	var per_side := clampi(max_per_side, 1, 4)
	var ai := {}
	for raw_side in ai_sides.keys():
		var ai_side := str(raw_side)
		var difficulty := str(ai_sides[raw_side]).strip_edges()
		if not work_sides.is_empty() and not work_sides.has(ai_side):
			return _fail("BAD_SIDE", "AI 阵营不属于该作品")
		if ai_side == side:
			return _fail("BAD_SIDE", "房主所在方不能设为 AI")
		if ai_side != _opponent_for(work_id, side):
			return _fail("BAD_SIDE", "只有对手方可以设为 AI")
		if difficulty == "":
			return _fail("BAD_CONFIG", "AI 难度为空")
		ai[ai_side] = difficulty
	seq += 1
	var room_id := "r_%d_%d" % [_now(), seq]
	var code := _new_code()
	var seats := {}
	for slot in _slot_ids_for(per_side):
		if slot == "a":
			seats[slot] = _make_seat(player, side, true, content_digest)
		else:
			seats[slot] = {}
	var room := {
		"roomId": room_id,
		"code": code,
		"name": room_name if room_name.strip_edges() != "" else "好友对局",
		"public": bool(public_room),
		"workId": work_id,
		"scenarioId": scenario_id,
		"contentDigest": content_digest,
		"seed": int(seed_value),
		"maxPerSide": per_side,
		"aiSides": ai,
		"hostSeat": "a",
		"hostSide": side,
		"guestSide": _opponent_for(work_id, side),
		"swapProposal": {},
		"rev": 1,
		"state": ST_WAITING,
		"matchId": "",
		"matchPort": 0,
		"matchInvites": {},
		"matchInvitePath": "",
		"matchPid": 0,
		"matchConfigPath": "",
		"matchLeasePath": "",
		"matchLeaseToken": "",
		"matchStartedAt": 0,
		"matchError": "",
		"createdAt": _now(),
		"updatedAt": _now(),
		"seats": seats,
	}
	rooms[room_id] = room
	by_code[code] = room_id
	return {"ok": true, "room": _public_room(room), "seat": "a",
		"token": str(room.seats["a"].token), "resumeToken": str(room.seats["a"].resumeToken)}


## 凭房号入席。私房必须带一次性邀请凭证；空席只给第一个申请人。
## side_pref 可选：指定加入哪一方（不填则按空席自动分配，先补对手方）。
func join_room(code: String, player: String, invite_token: String = "",
		content_digest: String = "", side_pref: String = "") -> Dictionary:
	var room_id := str(by_code.get(code, ""))
	if room_id == "":
		return _fail("NO_ROOM", "房号不存在")
	var room: Dictionary = rooms[room_id]
	if str(room.state) != ST_WAITING:
		return _fail("ROOM_CLOSED", "房间已经开局或关闭")
	if not bool(room.public):
		var host_seat: Dictionary = room.seats["a"]
		if invite_token == "" or not _matches_secret(invite_token, host_seat, "inviteToken"):
			return _fail("NEED_INVITE", "这是仅邀请房，需要房主的一次性邀请")
	if content_digest != "" and str(room.contentDigest) != "" \
			and str(room.contentDigest) != content_digest:
		return _fail(Proto.ERR_PACK_MISMATCH, "作品内容版本与房间不同")
	var slots: Array = _human_slot_ids(room)
	if side_pref != "":
		if (room.get("aiSides", {}) as Dictionary).has(side_pref):
			return _fail("BAD_SIDE", "该阵营已设为 AI，不能加入")
		if side_pref != str(room.hostSide) and side_pref != str(room.guestSide):
			return _fail("BAD_SIDE", "阵营不合法")
		slots = slots.filter(func(slot): return _side_of_slot(room, str(slot)) == side_pref)
	var empty := ""
	var take_over := false
	# 房主席（a）不参与加入分配：房主掉线由 expire_idle 关房，避免被人抢走房主身份。
	for slot in slots:
		if str(slot) == "a":
			continue
		if (room.seats[slot] as Dictionary).is_empty():
			empty = str(slot)
			break
	if empty == "":
		# 席位占位但已离线（玩家退出、掉线、被系统杀掉进程）时允许顶替：
		# 否则房号会永久卡在“席位已满”，房主也开不了局。房主席不顶替。
		for slot in slots:
			if str(slot) == "a":
				continue
			var s: Dictionary = room.seats[slot]
			if not s.is_empty() and not bool(s.get("online", true)):
				empty = str(slot)
				take_over = true
				break
	if empty == "":
		if side_pref != "":
			return _fail("ROOM_FULL", "该方席位已满，后来者不能顶替")
		if int(room.get("maxPerSide", 1)) <= 1:
			return _fail("ROOM_FULL", "两席已满，后来者不能顶替")
		return _fail("ROOM_FULL", "席位已满，后来者不能顶替")
	room.seats[empty] = _make_seat(player, _side_of_slot(room, empty),
		false, str(room.contentDigest))
	room["swapProposal"] = {}
	if not bool(room.public) and not _has_empty_human_slot(room):
		# 私房邀请是一次性的：人类席位坐满就吊销，避免后来者拿旧邀请再试。
		var host_seat: Dictionary = room.seats["a"]
		host_seat["inviteToken"] = ""
		host_seat["inviteTokenHash"] = ""
	room.rev = int(room.rev) + 1
	_reset_ready(room)
	var joined: Dictionary = room.seats[empty]
	var out := {"ok": true, "room": _public_room(room), "seat": str(empty),
		"token": str(joined.token), "resumeToken": str(joined.resumeToken)}
	if take_over:
		out["tookOver"] = true
	return out


func set_ready(seat_token: String, ready: bool, room_rev: int) -> Dictionary:
	var found := _find_by_token(seat_token)
	if found.is_empty():
		return _fail("NOT_JOINED", "席位凭证无效")
	var room: Dictionary = rooms[str(found.roomId)]
	var seat := str(found.seat)
	if str(room.state) != ST_WAITING:
		return _fail("ROOM_CLOSED", "房间已经开局或关闭")
	if room_rev != int(room.rev):
		return _fail("REV_MISMATCH", "房间配置已变化，请刷新后重新准备")
	room.seats[seat]["ready"] = bool(ready)
	room.updatedAt = _now()
	return {"ok": true, "room": _public_room(room), "seat": seat}


## 等待室配置：只允许房主改房名、公开范围、作品、剧本和阵营；开局后不可改。
## 改作品/剧本必须同时带上对应剧本的 contentDigest，两个席位都改挂新摘要，
## 否则开局前的同版校验仍会拿旧摘要放行。任何改动都会推进 rev 并
## 清空双方准备，防止用旧 rev 直接开局。
func update_room(seat_token: String, patch: Dictionary, room_rev: int) -> Dictionary:
	var found := _find_by_token(seat_token)
	if found.is_empty():
		return _fail("NOT_JOINED", "席位凭证无效")
	var room: Dictionary = rooms[str(found.roomId)]
	if str(found.seat) != "a":
		return _fail("NOT_HOST", "只有房主能改房间配置")
	if str(room.state) != ST_WAITING:
		return _fail("ROOM_CLOSED", "房间已经开局或关闭")
	if room_rev != int(room.rev):
		return _fail("REV_MISMATCH", "房间配置已变化，请刷新后重试")

	# 先把候选值全部校验完，再一次性写入，避免 name 先改了、
	# 后面的 hostSide/剧本校验失败却留下半套配置。
	var next_name := str(room.name)
	var next_public := bool(room.public)
	var next_work := str(room.workId)
	var next_host_side := str(room.hostSide)
	var next_guest_side := str(room.guestSide)
	var next_scenario := str(room.scenarioId)
	var next_digest := str(room.contentDigest)
	var next_ai: Dictionary = (room.get("aiSides", {}) as Dictionary).duplicate()
	var ai_changed := false
	var cur_per_side := int(room.get("maxPerSide", 1))
	var next_per_side := cur_per_side
	var per_side_changed := false
	var guest_present := _has_guest(room)
	# 只有作品/剧本 ID 真正变化才算重配，避免用“同值重配”或只改摘要
	# 绕过客席的换边同意。
	var reconfig := false
	if patch.has("workId"):
		reconfig = str(patch.get("workId", "")).strip_edges() != str(room.workId)
	if patch.has("scenarioId"):
		reconfig = reconfig \
			or str(patch.get("scenarioId", "")).strip_edges() != str(room.scenarioId)
	var requested_side := ""
	var changed := false
	var host_side_changed := false
	var work_changed := false
	var scenario_changed := false

	if patch.has("name"):
		next_name = str(patch.get("name", "")).strip_edges()
		if next_name == "":
			return _fail("BAD_NAME", "房名不能为空")
		changed = true
	if patch.has("public"):
		next_public = bool(patch.get("public", false))
		changed = true
	if patch.has("workId"):
		next_work = str(patch.get("workId", "")).strip_edges()
		if next_work == "":
			return _fail("BAD_WORK", "作品为空")
		work_changed = true
		changed = true
	if patch.has("hostSide"):
		requested_side = str(patch.get("hostSide", ""))
		if requested_side != "axis" and requested_side != "soviet" \
				and requested_side != "allied" and requested_side != "german":
			return _fail("BAD_SIDE", "阵营不合法")
		host_side_changed = true
		changed = true
		if not guest_present or reconfig or requested_side == str(room.hostSide):
			next_host_side = requested_side
			next_guest_side = _opponent_for(next_work, requested_side)
	if patch.has("scenarioId"):
		if not patch.has("contentDigest"):
			return _fail("BAD_CONFIG", "改剧本需要同时提交内容摘要")
		next_scenario = str(patch.get("scenarioId", "")).strip_edges()
		next_digest = str(patch.get("contentDigest", "")).strip_edges()
		if next_scenario == "":
			return _fail("BAD_WORK", "剧本为空")
		if next_digest == "":
			return _fail("BAD_CONFIG", "剧本内容摘要为空")
		scenario_changed = true
		changed = true
	elif patch.has("contentDigest"):
		return _fail("BAD_CONFIG", "内容摘要只能随剧本一起提交")
	if patch.has("aiSides"):
		var raw_ai = patch.get("aiSides", {})
		if not raw_ai is Dictionary:
			return _fail("BAD_CONFIG", "aiSides 必须是 {阵营: 难度}")
		next_ai = {}
		for raw_side in (raw_ai as Dictionary).keys():
			var ai_side := str(raw_side)
			var difficulty := str((raw_ai as Dictionary)[raw_side]).strip_edges()
			if difficulty == "":
				return _fail("BAD_CONFIG", "AI 难度为空")
			next_ai[ai_side] = difficulty
		ai_changed = true
		changed = true
	if patch.has("maxPerSide"):
		# 每方人数 1–4（1V1–4V4）：可在等待室随时调整席位槽。
		# 缩小人数时，超出新上限的席位若还有玩家（含离线/同方队友）先拒绝，避免把在座的人裁掉。
		var raw_ps = patch.get("maxPerSide", 0)
		if not (raw_ps is int or raw_ps is float):
			return _fail("BAD_CONFIG", "每方人数必须是 1–4")
		var ps := int(raw_ps)
		if ps < 1 or ps > 4:
			return _fail("BAD_CONFIG", "每方人数只能是 1–4（1V1–4V4）")
		if ps < cur_per_side:
			for seat_id in room.seats.keys():
				if _seat_index(str(seat_id)) <= ps:
					continue
				var seat: Dictionary = room.seats.get(seat_id, {})
				if not seat.is_empty():
					return _fail("SEAT_TAKEN",
						"席位 %s 还有玩家在座，不能缩小人数" % str(seat_id).to_upper())
		if ps != cur_per_side:
			next_per_side = ps
			per_side_changed = true
		changed = true
	if work_changed and not scenario_changed:
		return _fail("BAD_CONFIG", "改作品需要同时提交剧本与内容摘要")
	if work_changed or scenario_changed:
		var gate: Dictionary = NetCaps.scenario_gate(next_work, next_scenario)
		if not bool(gate.get("ok", false)):
			return _fail(Proto.ERR_UNSUPPORTED,
				str(gate.get("reason", "本剧本未开放联机")))
	var target_sides := _work_sides(next_work)
	if not target_sides.is_empty():
		if requested_side != "" and not target_sides.has(requested_side):
			return _fail("BAD_SIDE", "阵营不属于该作品")
		if work_changed and not patch.has("hostSide") and not target_sides.has(next_host_side):
			return _fail("BAD_CONFIG", "换作品需同时选阵营")
		if work_changed and not patch.has("hostSide"):
			next_guest_side = _opponent_for(next_work, next_host_side)
	if not changed:
		return _fail("BAD_CONFIG", "没有可改的配置")

	var side_will_change := host_side_changed and requested_side != str(room.hostSide)
	var proposal_pending := guest_present and side_will_change and not reconfig
	if proposal_pending and ai_changed:
		return _fail("SIDE_PENDING", "换边提议还在等对方回应，不能改 AI 配置")
	# 显式提交 aiSides 时严格校验；随换作品/换边带出来的旧 AI 由下面清理，不拦。
	var side_reassigned := (host_side_changed and not proposal_pending) \
		or (work_changed and not patch.has("hostSide") and not target_sides.is_empty())
	var future_guest_side := next_guest_side if side_reassigned else str(room.guestSide)
	var ai_seat_moves := {}
	if patch.has("aiSides"):
		for raw_side in next_ai.keys():
			var ai_side := str(raw_side)
			if not target_sides.is_empty() and not target_sides.has(ai_side):
				return _fail("BAD_SIDE", "AI 阵营不属于该作品")
			if ai_side == next_host_side:
				return _fail("BAD_SIDE", "房主所在方不能设为 AI")
			if ai_side != _opponent_for(next_work, next_host_side):
				return _fail("BAD_SIDE", "只有对手方可以设为 AI")
			# 按改配置后的席位方判断占用：整队换边/换作品时 a 系归新东家方、b 系归新对手方。
			var occ_seats: Array = []
			for raw_slot in room.seats.keys():
				var seat_now: Dictionary = room.seats[raw_slot]
				if seat_now.is_empty():
					continue
				if side_reassigned:
					if _seat_prefix(str(raw_slot)) == "b" and ai_side == future_guest_side:
						occ_seats.append(str(raw_slot))
				elif str(seat_now.get("side", "")) == ai_side:
					occ_seats.append(str(raw_slot))
			if not occ_seats.is_empty():
				# 只选模式（不动作品/剧本/阵营）时，自动把对手方真人并到同方空席，保持多人 PVE 可选。
				if side_reassigned or work_changed or scenario_changed:
					return _fail("SEAT_TAKEN", "该方还有玩家在座，不能设为 AI")
				var free_slots: Array = []
				for raw_slot in _slot_ids_for(next_per_side):
					var slot := str(raw_slot)
					if slot == "a" or _seat_prefix(slot) != "a":
						continue
					var s_free = room.seats.get(slot, {})
					if s_free.is_empty():
						free_slots.append(slot)
				if occ_seats.size() > free_slots.size():
					return _fail("SEAT_TAKEN",
						"同方席位不足，无法把对手方玩家并到同方设 AI；请先调大人数")
				for idx in occ_seats.size():
					ai_seat_moves[str(occ_seats[idx])] = str(free_slots[idx])

	room.name = next_name
	room.public = next_public
	if per_side_changed:
		var resized := {}
		for slot in _slot_ids_for(next_per_side):
			resized[slot] = room.seats.get(slot, {})
		room.seats = resized
		room["maxPerSide"] = next_per_side
	var config_applied := work_changed or scenario_changed or ai_changed or per_side_changed \
		or patch.has("name") or patch.has("public") \
		or (side_will_change and not proposal_pending)
	var old_guest_side := str(room.guestSide)
	if host_side_changed and not proposal_pending:
		room.hostSide = next_host_side
		room.guestSide = next_guest_side
		_set_side_slots(room, next_host_side, next_guest_side)
	if work_changed or scenario_changed:
		room.workId = next_work
		room.scenarioId = next_scenario
		room.contentDigest = next_digest
		for seat_id in room.seats.keys():
			var seat: Dictionary = room.seats[seat_id]
			if not seat.is_empty():
				seat["contentDigest"] = next_digest
		if work_changed and not patch.has("hostSide") and not target_sides.is_empty():
			room.guestSide = next_guest_side
			_set_side_slots(room, str(room.hostSide), next_guest_side)
	if not ai_seat_moves.is_empty():
		for raw_old in ai_seat_moves.keys():
			var old_slot := str(raw_old)
			var new_slot := str(ai_seat_moves[raw_old])
			var moved_seat: Dictionary = (room.seats[old_slot] as Dictionary).duplicate(true)
			moved_seat["side"] = str(room.hostSide)
			moved_seat["ready"] = false
			moved_seat["online"] = true
			moved_seat["lastSeen"] = _now()
			moved_seat.erase("leftAt")
			room.seats[new_slot] = moved_seat
			room.seats[old_slot] = {}
	if ai_changed or work_changed or scenario_changed or (host_side_changed and not proposal_pending):
		# 换作品/换阵营/换边后 AI 方若不合法（不属于该作品、或不在对手方）就清掉。
		# 整队换边（房主自选换边）时，原对手方 AI 跟着换到新的对手方，保持联机 PVE 模式。
		var clean_ai := {}
		for raw_side in next_ai.keys():
			var ai_side := str(raw_side)
			if host_side_changed and not proposal_pending and ai_side == old_guest_side:
				ai_side = str(room.guestSide)
			if not target_sides.is_empty() and not target_sides.has(ai_side):
				continue
			if ai_side == str(room.hostSide) or ai_side != str(room.guestSide):
				continue
			if _occupied_on_side(room, ai_side) > 0:
				continue
			clean_ai[ai_side] = str(next_ai[raw_side])
		room["aiSides"] = clean_ai
	if proposal_pending:
		# 对手已入席：只登记提议，真正换边等客席 reply_side 同意。
		room["swapProposal"] = {"hostSide": requested_side,
			"guestSide": _opponent_for(next_work, requested_side), "at": _now()}
	elif host_side_changed or work_changed or scenario_changed:
		room["swapProposal"] = {}
	room.rev = int(room.rev) + 1
	room.updatedAt = _now()
	if config_applied:
		_reset_ready(room)
	return {"ok": true, "room": _public_room(room), "seat": "a"}


## 客席回应房主换边提议。同意才真正改两席阵营；拒绝只撤销提议。
func reply_side(seat_token: String, accept: bool, room_rev: int) -> Dictionary:
	var found := _find_by_token(seat_token)
	if found.is_empty():
		return _fail("NOT_JOINED", "席位凭证无效")
	var room: Dictionary = rooms[str(found.roomId)]
	if _seat_prefix(str(found.seat)) != "b":
		return _fail("NOT_GUEST", "只有客席能回应换边提议")
	if str(room.state) != ST_WAITING:
		return _fail("ROOM_CLOSED", "房间已经开局或关闭")
	if room_rev != int(room.rev):
		return _fail("REV_MISMATCH", "房间配置已变化，请刷新后重试")
	var proposal: Dictionary = room.get("swapProposal", {})
	if proposal.is_empty():
		return _fail("NO_PROPOSAL", "当前没有换边提议")
	if accept:
		var host_side := str(proposal.get("hostSide", ""))
		var guest_side := str(proposal.get("guestSide", ""))
		if host_side == "" or guest_side == "":
			return _fail("BAD_SIDE", "换边提议数据不完整")
		room.hostSide = host_side
		room.guestSide = guest_side
		_set_side_slots(room, host_side, guest_side)
		# 换边后原 AI 方可能落到房主方，直接清掉 AI 配置。
		room["aiSides"] = {}
		_reset_ready(room)
	room["swapProposal"] = {}
	room.rev = int(room.rev) + 1
	room.updatedAt = _now()
	return {"ok": true, "room": _public_room(room), "seat": str(found.seat), "accepted": accept}


## 房主开局。双方都填席、同 rev、同内容摘要且都准备才通过；重复请求同 matchId。
func start_match(seat_token: String) -> Dictionary:
	var found := _find_by_token(seat_token)
	if found.is_empty():
		return _fail("NOT_JOINED", "席位凭证无效")
	var room_id := str(found.roomId)
	var room: Dictionary = rooms[room_id]
	if str(room.state) == ST_PLAYING:
		return {"ok": true, "matchId": str(room.matchId), "room": _public_room(room),
			"duplicate": true, "workId": str(room.workId),
			"scenarioId": str(room.scenarioId), "seed": int(room.get("seed", 0)),
			"seats": _occupied_seats_map(room),
			"aiSides": (room.get("aiSides", {}) as Dictionary).duplicate()}
	if str(room.state) != ST_WAITING:
		return _fail("ROOM_CLOSED", "房间已关闭")
	if str(found.seat) != "a":
		return _fail("NOT_HOST", "只有房主能开局")
	if not (room.get("swapProposal", {}) as Dictionary).is_empty():
		return _fail("SIDE_PENDING", "换边提议还在等对方回应")
	var ai: Dictionary = room.get("aiSides", {})
	if not ai.has(str(room.guestSide)) \
			and _occupied_on_side(room, str(room.guestSide)) == 0:
		return _fail("SEAT_EMPTY", "对手席还空着")
	# 人类席位（AI 方不占席位）：全部准备、全部在线、内容摘要一致才能开局。
	var human := 0
	var digest := ""
	for seat_id in room.seats.keys():
		var s: Dictionary = room.seats[seat_id]
		if s.is_empty() or ai.has(str(s.get("side", ""))):
			continue
		human += 1
		if not bool(s.get("ready", false)):
			if int(room.get("maxPerSide", 1)) <= 1:
				return _fail("NOT_READY", "双方都准备后才能开局")
			return _fail("NOT_READY", "所有玩家都准备后才能开局")
		if not bool(s.get("online", true)):
			return _fail("OFFLINE", "有一席不在线")
		var seat_digest := str(s.get("contentDigest", ""))
		if digest == "":
			digest = seat_digest
		elif seat_digest != digest:
			return _fail(Proto.ERR_PACK_MISMATCH, "双方作品内容版本不同")
	if human == 0:
		return _fail("SEAT_EMPTY", "没有玩家入席")
	var gate: Dictionary = NetCaps.scenario_gate(str(room.workId), str(room.scenarioId))
	if not bool(gate.get("ok", false)):
		return _fail(Proto.ERR_UNSUPPORTED, str(gate.get("reason", "本剧本未开放联机")))
	seq += 1
	room.matchId = "m_%d_%d" % [_now(), seq]
	room.state = ST_PLAYING
	room.matchPid = 0
	room.matchStartedAt = 0
	room.matchError = ""
	room.updatedAt = _now()
	return {"ok": true, "matchId": str(room.matchId), "room": _public_room(room),
		"duplicate": false, "workId": str(room.workId), "scenarioId": str(room.scenarioId),
		"seed": int(room.get("seed", 0)),
		"seats": _occupied_seats_map(room),
		"aiSides": (room.get("aiSides", {}) as Dictionary).duplicate()}


## 开局回滚：裁判进程未起或邀请没生成时，把已锁定的房间放回等待室。
## 只允许房主对同一 matchId 回滚；席位和准备状态保留，方便直接重试。
func abort_start(seat_token: String, match_id: String) -> Dictionary:
	var found := _find_by_token(seat_token)
	if found.is_empty():
		return _fail("NOT_JOINED", "席位凭证无效")
	if str(found.seat) != "a":
		return _fail("NOT_HOST", "只有房主能回滚开局")
	var room: Dictionary = rooms[str(found.roomId)]
	if str(room.state) != ST_PLAYING:
		return _fail("NOT_PLAYING", "房间还没有锁定开局")
	if match_id != "" and str(room.matchId) != match_id:
		return _fail("STALE_MATCH", "对局编号不一致")
	_reset_to_waiting(room, "")
	return {"ok": true, "room": _public_room(room)}


## 裁判租约巡检：大厅只做存活检查，不在大厅进程里装配棋局。
## 裁判异常退出时把房间放回等待室，保留双方席位与准备状态，房主可直接重开。
func refresh_leases() -> Dictionary:
	var changed: Array = []
	for room_id in rooms.keys():
		var room: Dictionary = rooms[room_id]
		if str(room.state) != ST_PLAYING:
			continue
		if _match_lease_configured(room):
			if MatchLeaseScript.valid(str(room.get("matchLeasePath", "")),
					str(room.get("matchId", "")),
					str(room.get("matchLeaseToken", ""))):
				continue
			if _try_restart(room):
				continue
			_reset_to_waiting(room, "裁判租约已失效，请重新开局", true)
			changed.append(_public_room(room))
			continue
		var pid := int(room.get("matchPid", 0))
		if pid <= 0:
			continue
		if _pid_alive(pid):
			continue
		if _try_restart(room):
			continue
		_reset_to_waiting(room, "裁判进程已退出，请重新开局", true)
		changed.append(_public_room(room))
	return {"ok": true, "changed": changed}


func _try_restart(room: Dictionary) -> bool:
	if not restart_fn.is_valid():
		return false
	var result = restart_fn.call(room)
	return result is Dictionary and bool((result as Dictionary).get("ok", false))


func _match_lease_configured(room: Dictionary) -> bool:
	return str(room.get("matchLeasePath", "")) != "" \
		and str(room.get("matchLeaseToken", "")) != ""


func _pid_alive(pid: int) -> bool:
	if is_pid_alive_fn.is_valid():
		return bool(is_pid_alive_fn.call(pid))
	return ProcessAlive.is_alive(pid)


func _reset_to_waiting(room: Dictionary, reason: String, clear_online: bool = false) -> void:
	room.state = ST_WAITING
	room.matchId = ""
	room.matchPort = 0
	room.matchInvites = {}
	room.matchInvitePath = ""
	room.matchPid = 0
	room.matchConfigPath = ""
	room.matchLeasePath = ""
	room.matchLeaseToken = ""
	room.matchStartedAt = 0
	room.matchError = reason
	room["swapProposal"] = {}
	# 裁判退出/大厅重启后，旧连接不一定还活着；先置离线，由客户端回到
	# 等待室后重新 lobby_online(true)，避免房主对着已离开的客席开局。
	if clear_online:
		_set_seats_online(room, false)
	room.updatedAt = _now()


func _set_seats_online(room: Dictionary, online: bool) -> void:
	var seats = room.get("seats", {})
	if not seats is Dictionary:
		return
	for seat_id in (seats as Dictionary).keys():
		var seat = (seats as Dictionary)[seat_id]
		if seat is Dictionary and not (seat as Dictionary).is_empty():
			seat["online"] = online



## 大厅拉起裁判后，把该局每个席位自己的直连邀请挂到房间上。
## 只有房主能挂；邀请原文只随本席 lobby_match 返回，不进入公开房间字段与落盘账本。
## 同时记录裁判写出的邀请文件路径：账本不存邀请原文，但大厅重启后可从这里
## 重新读取裁判刷新过的最新邀请，不必把明文凭证写进大厅索引。
func attach_match(seat_token: String, match_id: String, invites: Dictionary,
		port: int = 0, pid: int = 0, invite_path: String = "",
		config_path: String = "", lease_path: String = "",
		lease_token: String = "") -> Dictionary:
	var found := _find_by_token(seat_token)
	if found.is_empty():
		return _fail("NOT_JOINED", "席位凭证无效")
	if str(found.seat) != "a":
		return _fail("NOT_HOST", "只有房主能登记裁判邀请")
	var room: Dictionary = rooms[str(found.roomId)]
	if str(room.state) != ST_PLAYING or str(room.matchId) != match_id:
		return _fail("NOT_PLAYING", "房间还没有这一局")
	var clean := {}
	for seat in _occupied_seat_ids(room):
		var text := str(invites.get(seat, ""))
		if text != "":
			clean[seat] = text
	if clean.is_empty():
		return _fail("NO_INVITE", "裁判没有生成邀请")
	room["matchInvites"] = clean
	room["matchPort"] = int(port)
	if invite_path != "":
		room["matchInvitePath"] = invite_path
	if config_path != "":
		room["matchConfigPath"] = config_path
	if lease_path != "" and lease_token != "":
		room["matchLeasePath"] = lease_path
		room["matchLeaseToken"] = lease_token
	room["matchPid"] = int(pid)
	room["matchStartedAt"] = _now()
	room["matchError"] = ""
	room.updatedAt = _now()
	return {"ok": true}


## 自动重启裁判后由大厅内部登记新进程；不要求房主重新出示席位凭证。
## 只允许对仍在 playing 的原 matchId 使用，避免把已回滚/关闭的房间重新挂起。
func attach_restarted(room_id: String, match_id: String, invites: Dictionary,
		port: int = 0, pid: int = 0, invite_path: String = "",
		config_path: String = "", lease_path: String = "",
		lease_token: String = "") -> Dictionary:
	if not rooms.has(room_id):
		return _fail("NO_ROOM", "房间不存在")
	var room: Dictionary = rooms[room_id]
	if str(room.get("state", "")) != ST_PLAYING or str(room.get("matchId", "")) != match_id:
		return _fail("NOT_PLAYING", "房间已不在这一局")
	var clean := {}
	for seat in _occupied_seat_ids(room):
		var text := str(invites.get(seat, ""))
		if text != "":
			clean[seat] = text
	if clean.is_empty():
		return _fail("NO_INVITE", "裁判没有生成邀请")
	room["matchInvites"] = clean
	room["matchPort"] = int(port)
	room["matchInvitePath"] = invite_path
	room["matchConfigPath"] = config_path
	room["matchLeasePath"] = lease_path
	room["matchLeaseToken"] = lease_token
	room["matchPid"] = int(pid)
	room["matchStartedAt"] = _now()
	room["matchError"] = ""
	room.updatedAt = _now()
	return {"ok": true}


## 玩家凭本席凭证取自己的邀请。对手的邀请与房主凭证不会下发。
func match_for_seat(seat_token: String) -> Dictionary:
	var found := _find_by_token(seat_token)
	if found.is_empty():
		return _fail("NOT_JOINED", "席位凭证无效")
	var room: Dictionary = rooms[str(found.roomId)]
	if str(room.state) != ST_PLAYING:
		return _fail("NOT_PLAYING", "房间还没有开局")
	var seat := str(found.seat)
	var invite := str((room.get("matchInvites", {}) as Dictionary).get(seat, ""))
	if invite == "" and _reload_match_invites(room):
		invite = str((room.get("matchInvites", {}) as Dictionary).get(seat, ""))
	if invite == "":
		return _fail("NO_INVITE", "裁判邀请还没生成，请稍后重试")
	return {"ok": true, "matchId": str(room.matchId),
		"workId": str(room.workId), "scenarioId": str(room.scenarioId),
		"seed": int(room.get("seed", 0)), "seat": seat,
		"side": str((room.seats[seat] as Dictionary).get("side", "")),
		"port": int(room.get("matchPort", 0)), "invite": invite,
		"room": _public_room(room)}


## 大厅重启后内存里的 matchInvites 为空，但裁判进程还活着并在定期刷新
## 自己的邀请文件。读取该文件并确认 matchId 后，重新挂回本局邀请。
func _reload_match_invites(room: Dictionary) -> bool:
	var path := str(room.get("matchInvitePath", ""))
	if path == "" or not FileAccess.file_exists(path):
		return false
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Dictionary:
		return false
	var data: Dictionary = parsed
	if str(data.get("matchId", "")) != str(room.get("matchId", "")):
		return false
	var clean := {}
	for seat in _occupied_seat_ids(room):
		var text := str(data.get(seat, ""))
		if text != "":
			clean[seat] = text
	if clean.is_empty():
		return false
	room["matchInvites"] = clean
	room["matchPort"] = int(data.get("port", room.get("matchPort", 0)))
	return true


func set_online(seat_token: String, online: bool) -> Dictionary:
	var found := _find_by_token(seat_token)
	if found.is_empty():
		return _fail("NOT_JOINED", "席位凭证无效")
	var room: Dictionary = rooms[str(found.roomId)]
	room.seats[str(found.seat)]["online"] = bool(online)
	# 在线心跳只记 lastSeen，不动 updatedAt：否则每秒轮询会把“房间多久没人”
	# 一直刷成 0，空房永远回收不掉。
	room.seats[str(found.seat)]["lastSeen"] = _now()
	return {"ok": true}


## 离开房间：
##   - 等待室的房主离开 = 解散房间，房号立即释放，不留“无房主”的空壳；
##   - 等待室的客席离开保留席位，只标离线，误点/切后台可用原凭证回来；
##   - 对局中任何席位离开都只标离线，保留席位与凭证，不毁掉在途对局。
func leave_room(seat_token: String) -> Dictionary:
	var found := _find_by_token(seat_token)
	if found.is_empty():
		return _fail("NOT_JOINED", "席位凭证无效")
	var room: Dictionary = rooms[str(found.roomId)]
	var seat := str(found.seat)
	var playing := str(room.state) == ST_PLAYING
	if not playing and seat == str(room.get("hostSeat", "a")):
		room.state = ST_CLOSED
		by_code.erase(str(room.code))
		var pid := int(room.get("matchPid", 0))
		if pid > 0:
			room["matchPid"] = 0
		room.updatedAt = _now()
		return {"ok": true, "closed": true, "kept": false, "playing": false,
			"seat": seat, "room": _public_room(room), "token": seat_token,
			"pid": pid}
	room.seats[seat]["online"] = false
	room.seats[seat]["leftAt"] = _now()
	room.seats[seat]["lastSeen"] = _now()
	if not playing:
		room["swapProposal"] = {}
		room.rev = int(room.rev) + 1
		_reset_ready(room)
	room.updatedAt = _now()
	return {"ok": true, "kept": true, "playing": playing, "seat": seat,
		"room": _public_room(room), "token": seat_token}


## 凭原席位凭证回到房间（误离、切后台、短暂断线后重进）。
## 席位没有被销毁，所以不需要房主踢人，也不会占掉别人的空席。
func rejoin_room(seat_token: String) -> Dictionary:
	var found := _find_by_token(seat_token)
	if found.is_empty():
		return _fail("NOT_JOINED", "席位已失效，请用房号或邀请重新加入")
	var room: Dictionary = rooms[str(found.roomId)]
	if str(room.state) == ST_CLOSED:
		return _fail("ROOM_CLOSED", "房间已关闭，请让房主重开")
	var seat := str(found.seat)
	room.seats[seat]["online"] = true
	room.seats[seat].erase("leftAt")
	room.seats[seat]["lastSeen"] = _now()
	room.updatedAt = _now()
	return {"ok": true, "room": _public_room(room), "seat": seat,
		"token": seat_token,
		"resumeToken": str(room.seats[seat].get("resumeToken", ""))}


## 房主清掉某个客席：对手换机、卡在旧客户端或掉线不回来时，不必重开房。
## target_seat 默认 "b"（旧 1V1 口径）；多人同方可指定 b2/b3/b4 或 a2..a4。
## 自选换边：非房主玩家凭原席位凭证把自己移到对面阵营的空席。
## 席位凭证、昵称与续局凭证随席位走；换边后清空全员准备并推进 rev。
## 对面阵营是 AI 或席位已满时拒绝；房主换边仍走 update_room 的整队换边。
func switch_side(seat_token: String, room_rev: int = -1) -> Dictionary:
	var found := _find_by_token(seat_token)
	if found.is_empty():
		return _fail("NOT_JOINED", "席位凭证无效")
	var room: Dictionary = rooms[str(found.roomId)]
	if str(room.state) != ST_WAITING:
		return _fail("ROOM_CLOSED", "房间已经开局或关闭")
	if room_rev >= 0 and room_rev != int(room.rev):
		return _fail("REV_MISMATCH", "房间配置已变化，请刷新后重试")
	var seat_id := str(found.seat)
	if seat_id == "a":
		return _fail("NOT_GUEST", "房主请用改阵营或发起换边")
	var cur_side := _side_of_slot(room, seat_id)
	var target_side := str(room.guestSide) if cur_side == str(room.hostSide) else str(room.hostSide)
	if target_side == "" or target_side == cur_side:
		return _fail("BAD_SIDE", "目标阵营无效")
	if (room.get("aiSides", {}) as Dictionary).has(target_side):
		return _fail("BAD_SIDE", "该阵营已设为 AI，不能换边")
	var dest := ""
	for raw_slot in _human_slot_ids(room):
		var slot := str(raw_slot)
		if slot == "a" or _side_of_slot(room, slot) != target_side:
			continue
		if room.seats.has(slot) and (room.seats[slot] as Dictionary).is_empty():
			dest = slot
			break
	if dest == "":
		return _fail("SIDE_FULL", "对面阵营席位已满，无法换边")
	var seat: Dictionary = (room.seats[seat_id] as Dictionary).duplicate(true)
	seat["side"] = target_side
	seat["ready"] = false
	seat["online"] = true
	seat["lastSeen"] = _now()
	seat.erase("leftAt")
	room.seats[dest] = seat
	room.seats[seat_id] = {}
	room["swapProposal"] = {}
	# 换边会空出原席位；私房把旧的一次性邀请作废并换新，房主可继续邀请替补。
	var new_invite := ""
	if not bool(room.public):
		var host_seat: Dictionary = room.seats.get("a", {})
		if not host_seat.is_empty():
			new_invite = _new_token()
			host_seat["inviteToken"] = new_invite
			host_seat["inviteTokenHash"] = Proto.sha(new_invite)
	room.rev = int(room.rev) + 1
	_reset_ready(room)
	room.updatedAt = _now()
	var out := {"ok": true, "room": _public_room(room), "seat": dest, "from": seat_id,
		"side": target_side}
	if new_invite != "":
		out["inviteToken"] = new_invite
	return out


func kick_guest(seat_token: String, target_seat: String = "b") -> Dictionary:
	var found := _find_by_token(seat_token)
	if found.is_empty():
		return _fail("NOT_JOINED", "席位凭证无效")
	var room: Dictionary = rooms[str(found.roomId)]
	if str(found.seat) != "a":
		return _fail("NOT_HOST", "只有房主能移除对手")
	if str(room.state) != ST_WAITING:
		return _fail("ROOM_CLOSED", "房间已经开局或关闭")
	var target := target_seat if target_seat != "" else "b"
	if target == "a" or not room.seats.has(target):
		return _fail("BAD_SEAT", "没有这一席")
	if (room.seats[target] as Dictionary).is_empty():
		return {"ok": true, "room": _public_room(room), "empty": true}
	room.seats[target] = {}
	room["swapProposal"] = {}
	# 私房邀请是一次性的：清席后旧邀请（被清玩家手里那张）必须作废，
	# 同时给房主落一张新邀请随回执带回，避免房主只能复制到旧凭证。
	var new_invite := ""
	if not bool(room.public):
		var host_seat: Dictionary = room.seats.get("a", {})
		if not host_seat.is_empty():
			new_invite = _new_token()
			host_seat["inviteToken"] = new_invite
			host_seat["inviteTokenHash"] = Proto.sha(new_invite)
	room.rev = int(room.rev) + 1
	_reset_ready(room)
	room.updatedAt = _now()
	var out := {"ok": true, "room": _public_room(room), "seat": target}
	if new_invite != "":
		out["inviteToken"] = new_invite
	return out


## 回收没人用的房间，房号与裁判端口不能一直占着：
##   - 房间里两席都不在线，且最后一个离开的人已走 soft_idle 秒（等待室 90 秒）；
##   - 已开局的对局放宽到 playing_soft 秒，避免网络抖动直接毁局；
##   - 两席都为空（房主与客席都已清空）立即关；
##   - 连接没断但心跳早停（客户端被系统杀掉）超过 hard_idle 秒也关。
## 返回被关的房间与要一并结束的裁判 pid，由大厅入口去杀进程。
func expire_idle(soft_idle: int = 90, hard_idle: int = 3600,
		playing_soft: int = 600) -> Dictionary:
	var closed: Array = []
	var pids: Array = []
	var now := _now()
	for room_id in rooms.keys():
		var room: Dictionary = rooms[str(room_id)]
		if str(room.state) == ST_CLOSED:
			continue
		var both_off := true
		var empty := true
		var last_left := int(room.get("updatedAt", now))
		var newest_seen := 0
		for seat in room.seats.keys():
			var s: Dictionary = room.seats[seat]
			if s.is_empty():
				continue
			empty = false
			if bool(s.get("online", false)):
				both_off = false
			last_left = maxi(last_left, int(s.get("leftAt", 0)))
			newest_seen = maxi(newest_seen, int(s.get("lastSeen", 0)))
		var reason := ""
		if empty:
			reason = "empty"
		elif both_off:
			var limit := playing_soft if str(room.state) == ST_PLAYING else soft_idle
			if now - last_left >= limit:
				reason = "idle"
		elif newest_seen > 0 and now - newest_seen >= hard_idle:
			reason = "stale"
		if reason == "":
			continue
		room.state = ST_CLOSED
		by_code.erase(str(room.code))
		var pid := int(room.get("matchPid", 0))
		if pid > 0:
			pids.append(pid)
			room["matchPid"] = 0
		room.updatedAt = now
		closed.append(str(room_id))
	return {"closed": closed, "pids": pids}


## 公开房列表；私房整条不出现，连房名和房号都不给。
func list_rooms(work_filter: String = "") -> Array:
	var out: Array = []
	for room in rooms.values():
		var r: Dictionary = room
		if not bool(r.public) or str(r.state) == ST_CLOSED:
			continue
		if work_filter != "" and str(r.workId) != work_filter:
			continue
		out.append(_public_listing(r))
	out.sort_custom(func(a, b): return str(a.code) < str(b.code))
	return out


func get_room(room_id: String) -> Dictionary:
	if not rooms.has(room_id):
		return {}
	return _public_room(rooms[room_id])


func get_by_code(code: String) -> Dictionary:
	var id := str(by_code.get(code, ""))
	return get_room(id) if id != "" else {}


## 客机凭席位凭证查自己当前在哪一席（被房主设 AI 自动并到同方后席位号会变）。
func seat_in_room(code: String, token: String) -> String:
	if code == "" or token == "":
		return ""
	var room_id := str(by_code.get(code, ""))
	if room_id == "":
		return ""
	var found := _find_by_token(token)
	if str(found.get("roomId", "")) == room_id:
		return str(found.get("seat", ""))
	return ""


## 大厅重启用：房间账本整体导出。凭证只落摘要，不把可直接认领的原凭证写进索引；
## 客户端仍然只拿到自己那一席的原凭证。
func export_state() -> Dictionary:
	var safe: Dictionary = rooms.duplicate(true)
	for room_id in safe.keys():
		var room: Dictionary = safe[room_id]
		# 裁判邀请含可直接认领席位的凭证，不写进大厅账本；只保留裁判自己
		# 刷新的邀请文件路径，重启后从该文件重新挂回，不把明文凭证写进索引。
		room.erase("matchInvites")
		room.erase("matchPort")
		var seats = room.get("seats", {})
		if not seats is Dictionary:
			continue
		for seat_id in (seats as Dictionary).keys():
			var s = seats[seat_id]
			if not s is Dictionary or (s as Dictionary).is_empty():
				continue
			_hash_secret(s, "token")
			_hash_secret(s, "resumeToken")
			_hash_secret(s, "inviteToken")
	return {"format": 1, "seq": seq, "rooms": safe, "byCode": by_code.duplicate(true)}


func _hash_secret(seat: Dictionary, field: String) -> void:
	var raw := str(seat.get(field, ""))
	if raw == "":
		seat.erase(field)
		return
	seat.erase(field)
	seat[field + "Hash"] = Proto.sha(raw)


func import_state(data: Dictionary) -> bool:
	if not data.has("rooms") or not (data.rooms is Dictionary):
		return false
	rooms = (data.rooms as Dictionary).duplicate(true)
	by_code = (data.get("byCode", {}) as Dictionary).duplicate(true)
	seq = int(data.get("seq", 0))
	# 大厅重启后所有旧 WSS 连接都已断开，在线标记不能从旧账本继承；
	# 各席重新进房/准备/取邀请时会再次置为在线。
	for room_id in rooms.keys():
		var room: Dictionary = rooms[room_id]
		_set_seats_online(room, false)
		if str(room.get("state", "")) != ST_PLAYING:
			continue
		if _match_lease_configured(room):
			if not MatchLeaseScript.valid(str(room.get("matchLeasePath", "")),
					str(room.get("matchId", "")),
					str(room.get("matchLeaseToken", ""))):
				if _try_restart(room):
					continue
				_reset_to_waiting(room, "大厅重启：裁判租约已失效，请重新开局", true)
				continue
		else:
			if int(room.get("matchPid", 0)) <= 0:
				_reset_to_waiting(room, "大厅重启：没有裁判租约，请重新开局", true)
				continue
			if not _pid_alive(int(room.get("matchPid", 0))):
				if _try_restart(room):
					continue
				_reset_to_waiting(room, "大厅重启：裁判进程已退出，请重新开局", true)
				continue
		var invite_path := str(room.get("matchInvitePath", ""))
		if invite_path == "" or not FileAccess.file_exists(invite_path):
			_reset_to_waiting(room, "大厅重启：找不到裁判邀请文件，请重新开局", true)
	return true


func save_to(path: String) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(export_state(), "  "))
	f.close()
	return DirAccess.rename_absolute(tmp, path) == OK


static func load_from(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed is Dictionary and (parsed as Dictionary).get("format", 0) == 1:
		return parsed
	return {}


## 同一个索引/存档目录只允许一个大厅实例持有写权。锁文件记录持有者 pid、
## 随机 token 和最后心跳时间；大厅每 2s 续租。旧进程异常退出后心跳过期即可
## 接管，活着的旧大厅则拒绝启动，避免两个大厅同时改写账本或各自拉起同一局裁判。
const INDEX_LEASE_TTL_SEC := 20


static func lease_path(index_path: String) -> String:
	return index_path + ".lease"


static func read_index_lease(index_path: String) -> Dictionary:
	var path := lease_path(index_path)
	if path == "" or not FileAccess.file_exists(path):
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}


static func acquire_index_lease(index_path: String, owner_pid: int = 0) -> Dictionary:
	if index_path == "":
		return {"ok": false, "code": "BAD_PATH", "error": "索引路径为空"}
	if owner_pid <= 0:
		owner_pid = OS.get_process_id()
	var now := int(Time.get_unix_time_from_system())
	var old := read_index_lease(index_path)
	var old_pid := int(old.get("pid", 0))
	var old_updated := int(old.get("updatedAt", old.get("startedAt", 0)))
	# 心跳新鲜但持有进程已经不在了（例如大厅被直接 kill 后立即重启），
	# 不能因为旧心跳还在 TTL 内就拒绝接管；否则重启要白等最多 20 秒。
	var holder_alive := ProcessAlive.is_alive(old_pid)
	if old_pid > 0 and old_pid != owner_pid and holder_alive \
			and now - old_updated < INDEX_LEASE_TTL_SEC:
		return {"ok": false, "code": "ALREADY_RUNNING",
			"error": "另一个大厅实例仍在运行",
			"holderPid": old_pid,
			"holderStartedAt": int(old.get("startedAt", 0))}
	var token := Crypto.new().generate_random_bytes(16).hex_encode()
	var data := {"format": 1, "pid": owner_pid, "token": token,
		"startedAt": now, "updatedAt": now}
	if not _write_index_lease(index_path, data):
		return {"ok": false, "code": "BAD_LEASE", "error": "索引租约无法写入"}
	return {"ok": true, "token": token, "path": lease_path(index_path),
		"pid": owner_pid}


static func touch_index_lease(index_path: String, token: String) -> bool:
	var old := read_index_lease(index_path)
	if not _token_eq_static(token, str(old.get("token", ""))):
		return false
	var data := old.duplicate(true)
	data["updatedAt"] = int(Time.get_unix_time_from_system())
	return _write_index_lease(index_path, data)


static func release_index_lease(index_path: String, token: String) -> bool:
	var path := lease_path(index_path)
	if not FileAccess.file_exists(path):
		return true
	var old := read_index_lease(index_path)
	if not _token_eq_static(token, str(old.get("token", ""))):
		return false
	return DirAccess.remove_absolute(path) == OK


static func _write_index_lease(index_path: String, data: Dictionary) -> bool:
	var path := lease_path(index_path)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var tmp := path + ".tmp." + str(OS.get_process_id())
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(data, "  "))
	f.close()
	return DirAccess.rename_absolute(tmp, path) == OK


static func _token_eq_static(a: String, b: String) -> bool:
	if a == "" or b == "":
		return false
	return Crypto.new().constant_time_compare(a.to_utf8_buffer(), b.to_utf8_buffer())


## 私房邀请：只给房主席位的一次性凭证；不写进公开列表。
func invite_for_host(seat_token: String) -> Dictionary:
	var found := _find_by_token(seat_token)
	if found.is_empty():
		return _fail("NOT_JOINED", "席位凭证无效")
	var room: Dictionary = rooms[str(found.roomId)]
	if str(found.seat) != "a":
		return _fail("NOT_HOST", "只有房主能生成邀请")
	var host: Dictionary = room.seats["a"]
	if str(host.get("inviteToken", "")) == "":
		# 从落盘账本恢复后只剩摘要；旧邀请无法继续用，由房主重新生成一张。
		host["inviteToken"] = _new_token()
		host["inviteTokenHash"] = Proto.sha(str(host.inviteToken))
	room.updatedAt = _now()
	return {"ok": true, "code": str(room.code), "inviteToken": str(host.inviteToken),
		"room": _public_room(room)}


func _make_seat(player: String, side: String, host: bool, content_digest: String) -> Dictionary:
	return {
		"player": player,
		"side": side,
		"host": host,
		"ready": false,
		"online": true,
		"token": _new_token(),
		"resumeToken": _new_token(),
		"inviteToken": _new_token() if host else "",
		"contentDigest": content_digest,
	}


func _slot_ids_for(per_side: int) -> Array:
	var out: Array = []
	for prefix in ["a", "b"]:
		for i in per_side:
			out.append(prefix if i == 0 else "%s%d" % [prefix, i + 1])
	return out


func _seat_prefix(seat_id: String) -> String:
	return "a" if seat_id.begins_with("a") else "b"


func _seat_index(seat_id: String) -> int:
	if seat_id.length() <= 1:
		return 1
	return int(seat_id.substr(1))


func _side_of_slot(room: Dictionary, seat_id: String) -> String:
	return str(room.hostSide) if _seat_prefix(seat_id) == "a" else str(room.guestSide)


## 可被玩家加入/顶替的席位槽（跳过 AI 方的槽），按“哪边人少补哪边”的顺序：
## 先对手方 b，再房主方队友 a2，再 b2、a3、b3、a4、b4（1V1 时只有 [b]）。
func _human_slot_ids(room: Dictionary) -> Array:
	var ai: Dictionary = room.get("aiSides", {})
	var a_slots: Array = []
	var b_slots: Array = []
	for slot in _slot_ids_for(int(room.get("maxPerSide", 1))):
		if not room.seats.has(slot) or str(slot) == "a":
			continue
		if ai.has(_side_of_slot(room, str(slot))):
			continue
		if _seat_prefix(str(slot)) == "b":
			b_slots.append(str(slot))
		else:
			a_slots.append(str(slot))
	var out: Array = []
	if not b_slots.is_empty():
		out.append(b_slots.pop_front())
	while not b_slots.is_empty() or not a_slots.is_empty():
		if not a_slots.is_empty():
			out.append(a_slots.pop_front())
		if not b_slots.is_empty():
			out.append(b_slots.pop_front())
	return out


func _has_empty_human_slot(room: Dictionary) -> bool:
	for slot in _human_slot_ids(room):
		if slot == "a":
			continue
		if (room.seats[slot] as Dictionary).is_empty():
			return true
	return false


func _occupied_seat_ids(room: Dictionary) -> Array:
	var out: Array = []
	for slot in _slot_ids_for(int(room.get("maxPerSide", 1))):
		if room.seats.has(slot) and not (room.seats[slot] as Dictionary).is_empty():
			out.append(slot)
	for seat_id in room.seats.keys():
		if not out.has(str(seat_id)) and not (room.seats[seat_id] as Dictionary).is_empty():
			out.append(str(seat_id))
	return out


func _occupied_seats_map(room: Dictionary) -> Dictionary:
	var out := {}
	for seat_id in _occupied_seat_ids(room):
		out[seat_id] = str((room.seats[seat_id] as Dictionary).get("side", ""))
	return out


func _occupied_on_side(room: Dictionary, side: String) -> int:
	var n := 0
	for seat_id in _occupied_seat_ids(room):
		if str((room.seats[seat_id] as Dictionary).get("side", "")) == side:
			n += 1
	return n


## 对手方（b 系席位）是否有真人入席。同方队友（a2..a4）不参与换边同意，
## 只认 b 系：reply_side 也只接受 b 系席，把队友算进来会让提议永远没人能答。
func _has_guest(room: Dictionary) -> bool:
	for seat_id in _occupied_seat_ids(room):
		if _seat_prefix(str(seat_id)) == "b":
			return true
	return false


func _set_side_slots(room: Dictionary, host_side: String, guest_side: String) -> void:
	for seat_id in room.seats.keys():
		var seat: Dictionary = room.seats[seat_id]
		if not seat.is_empty():
			seat["side"] = host_side if _seat_prefix(str(seat_id)) == "a" else guest_side


func _public_room(room: Dictionary) -> Dictionary:
	var seats := {}
	var ai: Dictionary = room.get("aiSides", {})
	var host_side := str(room.hostSide)
	var guest_side := str(room.guestSide)
	for slot in _slot_ids_for(int(room.get("maxPerSide", 1))):
		var s: Dictionary = room.seats.get(slot, {})
		var side := host_side if _seat_prefix(str(slot)) == "a" else guest_side
		if ai.has(side):
			continue
		seats[slot] = {} if s.is_empty() else {
			"seat": slot, "player": str(s.player), "side": str(s.side),
			"host": bool(s.host), "ready": bool(s.ready), "online": bool(s.online),
		}
	return {
		"roomId": str(room.roomId), "code": str(room.code), "name": str(room.name),
		"public": bool(room.public), "workId": str(room.workId),
		"scenarioId": str(room.scenarioId), "contentDigest": str(room.contentDigest),
		"seed": int(room.get("seed", 0)),
		"maxPerSide": int(room.get("maxPerSide", 1)),
		"aiSides": ai.duplicate(),
		"hostSeat": str(room.hostSeat), "hostSide": str(room.hostSide),
		"guestSide": str(room.guestSide), "rev": int(room.rev),
		"swapProposal": (room.get("swapProposal", {}) as Dictionary).duplicate(true),
		"state": str(room.state), "matchId": str(room.matchId),
		"matchError": str(room.get("matchError", "")),
		"seats": seats,
	}


func _public_listing(room: Dictionary) -> Dictionary:
	var p := _public_room(room)
	p.erase("contentDigest")
	return p


func _reset_ready(room: Dictionary) -> void:
	for seat in room.seats.keys():
		var s: Dictionary = room.seats[seat]
		if not s.is_empty():
			s["ready"] = false


func _find_by_token(token: String) -> Dictionary:
	if token == "":
		return {}
	for room_id in rooms.keys():
		var room: Dictionary = rooms[room_id]
		for seat in room.seats.keys():
			var s: Dictionary = room.seats[seat]
			if s.is_empty():
				continue
			if _matches_secret(token, s, "token") \
					or _matches_secret(token, s, "resumeToken"):
				return {"roomId": str(room_id), "seat": str(seat)}
	return {}


## 兼容两种账本：内存/旧版存原凭证，导出后只存 sha256 摘要。
func _matches_secret(provided: String, seat: Dictionary, field: String) -> bool:
	if provided == "":
		return false
	if _token_eq(provided, str(seat.get(field, ""))):
		return true
	return _token_eq(Proto.sha(provided), str(seat.get(field + "Hash", "")))


func _new_code() -> String:
	for i in 64:
		seq += 1
		var code := "%06d" % ((_now() * 7 + seq * 13) % 1000000)
		if not by_code.has(code):
			return code
	return "%06d" % (seq % 1000000)


func _new_token() -> String:
	return Crypto.new().generate_random_bytes(16).hex_encode()


func _token_eq(a: String, b: String) -> bool:
	if a == "" or b == "":
		return false
	return Crypto.new().constant_time_compare(a.to_utf8_buffer(), b.to_utf8_buffer())


func _work_sides(work_id: String) -> Array:
	var profile = WorkRegistry.create(work_id)
	if profile == null:
		return []
	return profile.side_ids()


## 对手阵营按作品自己的 side_ids 取，不能把 FJ 的 axis 对手写成 soviet；
## 作品缺档案时才退回旧的 SCS 默认配对。
func _opponent_for(work_id: String, side: String) -> String:
	for raw in _work_sides(work_id):
		var sid := str(raw)
		if sid != side:
			return sid
	return _other_side(side)


func _other_side(side: String) -> String:
	if side == "axis":
		return "soviet"
	if side == "soviet":
		return "axis"
	if side == "allied":
		return "german"
	if side == "german":
		return "allied"
	return ""


func _fail(code: String, detail: String) -> Dictionary:
	return {"ok": false, "code": code, "error": detail}
