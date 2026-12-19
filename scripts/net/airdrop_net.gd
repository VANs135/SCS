class_name NetAirdrop
extends RefCounted

## 空降联机适配层：把不同作品的空降流程分开，不把 FJ 的空运规划
## 和 INS 的直接投送塞进同一个命令。
##
## FJ 5.1：Ju-52 规划由轴心提交，结算后防空由盟军作答、飘散/地形损失由轴心作答；
## 裁判逐单推进，视图只把当前待选交给应作答的一方。
## FJ 的 PRE_BARRAGE 也走同一套 air_plan 命令（空中弹幕），由行动方规划、
## 对方以 AA 待选作答；账本键和规划器按当前阶段切换。
## INS 5.4：历史落点直接投送，空投点、落点、散落、滑翔机修正都由裁判结算。

const Caps = preload("res://scripts/net/net_caps.gd")
const Proto = preload("res://scripts/net/protocol.gd")

const K_DROP := "air_drop"
const K_ADJUST := "air_adjust"
const K_DZ_CHOOSE := "air_dz_choose"
const K_DZ_PLACE := "air_dz_place"
const K_DZ_UNPLACE := "air_dz_unplace"
const K_DZ_HISTORICAL := "air_dz_historical"
const K_DZ_CONFIRM := "air_dz_confirm"
const K_PLAN := "air_plan"
const K_PLAN_CANCEL := "air_plan_cancel"
const K_PLAN_HISTORICAL := "air_plan_historical"
const K_PLAN_RESOLVE := "air_plan_resolve"
const K_CHOICE := "air_choice"

const DZ_KINDS := [K_DZ_CHOOSE, K_DZ_PLACE, K_DZ_UNPLACE, K_DZ_HISTORICAL, K_DZ_CONFIRM]


static func mode(state) -> String:
	if state == null or state.profile == null:
		return Caps.AIR_NONE
	var work := str(state.profile.work_id)
	if Caps.air_mode(work) == Caps.AIR_FJ_PLANNING:
		return Caps.AIR_FJ_PLANNING
	if Caps.air_mode(work) != Caps.AIR_INS_HISTORICAL:
		return Caps.AIR_NONE
	if not state.has_method("airdrop_enabled") or not state.airdrop_enabled():
		return Caps.AIR_NONE
	return Caps.AIR_INS_HISTORICAL


static func supports(kind: String) -> bool:
	return kind in [K_DROP, K_ADJUST, K_DZ_CHOOSE, K_DZ_PLACE, K_DZ_UNPLACE,
		K_DZ_HISTORICAL, K_DZ_CONFIRM, K_PLAN, K_PLAN_CANCEL, K_PLAN_HISTORICAL,
		K_PLAN_RESOLVE, K_CHOICE]


static func handle(state, side: String, kind: String, payload: Dictionary) -> Dictionary:
	match mode(state):
		Caps.AIR_FJ_PLANNING:
			return _handle_fj(state, side, kind, payload)
		Caps.AIR_INS_HISTORICAL:
			return _handle_ins(state, side, kind, payload)
	return {"ok": false, "error": Proto.ERR_UNSUPPORTED,
		"detail": "本作品的空降流程尚未接入联机"}


## FJ 的待选可能由防守方（防空）或轴心（飘散/地形损失）作答。
## MatchSession 的 active_side 门禁不能直接套在 air_choice 上。
static func side_can_act(state, side: String, kind: String) -> bool:
	if mode(state) == Caps.AIR_INS_HISTORICAL:
		# INS 的 DZ/LZ 放置发生在初设前置步，行动方未必等于 active_side；
		# 只有空降方本席能改自己的标记，敌方仍被挡在外面。
		if kind in DZ_KINDS:
			var dz_open := bool(state.dz_active)
			# 历史多选标记选完后自动确认会关门；初设结束前仍允许对本方
			# historicalAlt 标记发收回/改选，由状态层判断具体标记是否可改。
			if kind == K_DZ_UNPLACE and str(state.dz_mode) == "historical" \
					and bool(state.setup_active):
				dz_open = true
			return dz_open and side == str(state.dz_side)
		return false
	if kind != K_CHOICE or mode(state) != Caps.AIR_FJ_PLANNING:
		return false
	var c = _fj_planner(state)
	if c == null:
		return false
	var pending: Dictionary = c.controls().get("pending", {})
	if pending.is_empty():
		return false
	return _fj_pending_owner(pending) == side


static func view_for(state, side: String, last: Dictionary = {}) -> Dictionary:
	match mode(state):
		Caps.AIR_FJ_PLANNING:
			return _view_fj(state, side, last)
		Caps.AIR_INS_HISTORICAL:
			return _view_ins(state, side, last)
	return {}


# ---------------------------------------------------------------- FJ

static func _fj_pending_owner(pending: Dictionary) -> String:
	var owner := str(pending.get("side", ""))
	return owner if owner != "" else "axis"


## 空降订单里能给对手看的只有盘面标记本身：哪一格、什么方式、有没有落地或中止。
## 预算、余量、待选和计划细节留在规划方本席，不随投影出去。
const ORDER_PUBLIC_KEYS := ["uid", "hex", "mode", "landed", "gone", "aborted", "reduced"]


static func _public_orders(value):
	if value is Dictionary:
		var out := {}
		for key in (value as Dictionary).keys():
			var one := _public_order((value as Dictionary)[key])
			if not one.is_empty():
				out[str(key)] = one
		return out
	if value is Array:
		var arr: Array = []
		for item in value:
			var one := _public_order(item)
			if not one.is_empty():
				arr.append(one)
		return arr
	return {}


static func _public_order(order) -> Dictionary:
	var out := {}
	if not order is Dictionary:
		return out
	for key in ORDER_PUBLIC_KEYS:
		if (order as Dictionary).has(key):
			out[key] = (order as Dictionary)[key]
	return out


## FJ 在空降阶段用空运规划器，在炮击前阶段用空中弹幕规划器；两者共用
## 同一套 air_plan / air_choice 命令与账本形状。
static func _fj_planner(state):
	if state == null or state.profile == null:
		return null
	var phase := int(state.phase)
	if phase == GameState.Phase.AIR_DROP:
		return state.airdrop_mod
	if phase == GameState.Phase.PRE_BARRAGE:
		return state.profile.get("air_support")
	return null


static func _fj_planner_side(state, c) -> String:
	if int(state.phase) == GameState.Phase.PRE_BARRAGE:
		return str(c._ledger().get("side", state.active_side))
	return "axis"


static func _fj_planner_key(state) -> String:
	return "airSupport" if int(state.phase) == GameState.Phase.PRE_BARRAGE else "airlift"


static func _handle_fj(state, side: String, kind: String, payload: Dictionary) -> Dictionary:
	var phase := int(state.phase)
	if phase != GameState.Phase.AIR_DROP and phase != GameState.Phase.PRE_BARRAGE:
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "当前不是空降或空中弹幕阶段"}
	var c = _fj_planner(state)
	if c == null:
		return {"ok": false, "error": Proto.ERR_UNSUPPORTED,
			"detail": "本剧本没有 FJ 空中规划器"}
	var planner_side := _fj_planner_side(state, c)
	var planner_label := "FJ 空中弹幕" if phase == GameState.Phase.PRE_BARRAGE else "FJ 空运"
	var l: Dictionary = c._ledger()
	var stage := str(l.get("stage", "closed"))
	match kind:
		K_PLAN:
			if side != planner_side:
				return {"ok": false, "error": Proto.ERR_WRONG_SEAT,
					"detail": "%s由%s规划" % [planner_label, state.side_name(planner_side)]}
			if stage != "planning":
				return {"ok": false, "error": Proto.ERR_ILLEGAL,
					"detail": "当前不在规划阶段"}
			var uid := str(payload.get("uid", ""))
			var hx := str(payload.get("hex", ""))
			var choice := str(payload.get("choice", ""))
			var queued: Dictionary = c.queue_order(uid, hx, choice)
			if not bool(queued.get("ok", false)):
				return {"ok": false, "error": Proto.ERR_ILLEGAL,
					"detail": str(queued.get("reason", "不能安排这枚算子"))}
			return {"ok": true, "last": {"kind": K_PLAN, "uid": uid, "hex": hx,
				"planner": _fj_planner_key(state)}}
		K_PLAN_CANCEL:
			if side != planner_side:
				return {"ok": false, "error": Proto.ERR_WRONG_SEAT,
					"detail": "%s由%s规划" % [planner_label, state.side_name(planner_side)]}
			var cancel_uid := str(payload.get("uid", ""))
			if not c.cancel_order(cancel_uid):
				return {"ok": false, "error": Proto.ERR_ILLEGAL,
					"detail": "这枚算子没有可取消的安排"}
			return {"ok": true, "last": {"kind": K_PLAN_CANCEL, "uid": cancel_uid}}
		K_PLAN_HISTORICAL:
			if side != planner_side:
				return {"ok": false, "error": Proto.ERR_WRONG_SEAT,
					"detail": "%s由%s规划" % [planner_label, state.side_name(planner_side)]}
			if stage != "planning":
				return {"ok": false, "error": Proto.ERR_ILLEGAL,
					"detail": "当前不在规划阶段"}
			var count: int = c.queue_historical()
			if count <= 0:
				return {"ok": false, "error": Proto.ERR_ILLEGAL,
					"detail": "没有可用的历史落点"}
			return {"ok": true, "last": {"kind": K_PLAN_HISTORICAL, "count": count}}
		K_PLAN_RESOLVE:
			if side != planner_side:
				return {"ok": false, "error": Proto.ERR_WRONG_SEAT,
					"detail": "%s由%s结算" % [planner_label, state.side_name(planner_side)]}
			if not c.resolve_orders():
				return {"ok": false, "error": Proto.ERR_ILLEGAL,
					"detail": "没有可结算的空中任务"}
			return {"ok": true, "last": {"kind": K_PLAN_RESOLVE,
				"planner": _fj_planner_key(state)}}
		K_CHOICE:
			var pending: Dictionary = c.controls().get("pending", {})
			if pending.is_empty():
				return {"ok": false, "error": Proto.ERR_ILLEGAL,
					"detail": "当前没有待结算的选择"}
			var owner := _fj_pending_owner(pending)
			if side != owner:
				return {"ok": false, "error": Proto.ERR_WRONG_SEAT,
					"detail": "这次待选由%s作答" % state.side_name(owner)}
			# FJ 1.8 防空窗：可一次勾选多门炮再点开火，由裁判按同一格提交整批。
			if payload.has("choices") and not (payload.get("choices", []) as Array).is_empty():
				if str(pending.get("type", "")) != "aaGuns":
					return {"ok": false, "error": Proto.ERR_ILLEGAL,
						"detail": "当前不是防空选炮"}
				if not c.has_method("commit_aa_guns"):
					return {"ok": false, "error": Proto.ERR_UNSUPPORTED,
						"detail": "这个规划器不支持防空多选"}
				var picked_guns: Dictionary = c.commit_aa_guns(
					str(pending.get("hex", "")), (payload.get("choices", []) as Array).duplicate())
				if not bool(picked_guns.get("ok", false)):
					return {"ok": false, "error": Proto.ERR_ILLEGAL,
						"detail": str(picked_guns.get("reason", "不能这样选择"))}
				return {"ok": true, "last": {"kind": K_CHOICE}}
			# 防空先选格再选炮：本地走 choose_aa_hex 打开炮卡窗，联机也必须
			# 走同一条路，不能落到旧的“自动替玩家挑一门炮”通道。
			if str(pending.get("type", "")) == "aa" \
					and str(payload.get("choice", "")) != "" and c.has_method("choose_aa_hex"):
				var opened: Dictionary = c.choose_aa_hex(str(payload.get("choice", "")))
				if not bool(opened.get("ok", false)):
					return {"ok": false, "error": Proto.ERR_ILLEGAL,
						"detail": str(opened.get("reason", "不能选择这一格"))}
				return {"ok": true, "last": {"kind": K_CHOICE}}
			var picked: Dictionary = c.confirm_choice(str(payload.get("choice", "")))
			if not bool(picked.get("ok", false)):
				return {"ok": false, "error": Proto.ERR_ILLEGAL,
					"detail": str(picked.get("reason", "不能这样选择"))}
			return {"ok": true, "last": {"kind": K_CHOICE}}
	return {"ok": false, "error": Proto.ERR_UNKNOWN_KIND}


static func _view_fj(state, side: String, last: Dictionary) -> Dictionary:
	var c = state.airdrop_mod
	var phase := int(state.phase)
	var air_support = state.profile.get("air_support") if state.profile != null else null
	if phase == GameState.Phase.PRE_BARRAGE and air_support != null:
		c = air_support
	if c == null:
		return {"mode": Caps.AIR_FJ_PLANNING}
	var planner_key := _fj_planner_key(state) if _fj_planner(state) != null else "airlift"
	var planner_side := _fj_planner_side(state, c) if _fj_planner(state) != null else "axis"
	var full: Dictionary = c._ledger().duplicate(true)
	var view := {"mode": Caps.AIR_FJ_PLANNING, "planner": planner_key}
	if planner_key == "airSupport":
		# 此阶段 ledger 只含空中弹幕。另发公开的 Ju-52 累计损失，供重连时计分。
		view["airliftLost"] = int(state.vp_ledger.get("airlift", {}).get("lost", 0))
	if side == planner_side:
		# 规划方需要订单、余量、待选和阶段；只给规划方本机。
		# 但对手的防空待选不能夹在规划方账本里：否则窗口会显示对手的
		# 防空炮/高亮格/点数，既误导操作也泄露防守选择。
		var own := full.duplicate(true)
		var ahead: Dictionary = own.get("pending", {})
		if not ahead.is_empty() and _fj_pending_owner(ahead) != planner_side:
			own["pending"] = {}
		view["ledger"] = own
		view["dropSelected"] = str(state.drop_selected)
	else:
		# 对手只拿公开数字和轮到自己作答的防空待选，不看规划方的预定目标。
		# 账本保留规划器要读的键，否则本机 controls() 会取空键报错。
		var pub := {}
		if planner_key == "airSupport":
			pub = {
				"turn": int(full.get("turn", 0)),
				"side": str(full.get("side", "")),
				"stage": str(full.get("stage", "closed")),
				"budget": int(full.get("budget", 0)),
				"reserve": {},
				"orders": {},
				"pending": {},
			}
		else:
			pub = {
				"turn": int(full.get("turn", 0)),
				"stage": str(full.get("stage", "closed")),
				"remaining": int(full.get("remaining", 0)),
				"flown": int(full.get("flown", 0)),
				"lost": int(full.get("lost", 0)),
				"wrecks": (full.get("wrecks", {}) as Dictionary).duplicate(true),
				"heads": (full.get("heads", {}) as Dictionary).duplicate(true),
				"destroyedHeads": {},
				"damage": {},
				"attempted": {},
				"orders": _public_orders(full.get("orders", {})),
				"queue": _public_orders(full.get("queue", [])),
				"pending": {},
			}
		var pending: Dictionary = full.get("pending", {})
		if not pending.is_empty() and _fj_pending_owner(pending) == side:
			pub["pending"] = pending.duplicate(true)
		view["ledger"] = pub
	if side == planner_side and not last.is_empty():
		view["last"] = last.duplicate(true)
	return view


# ---------------------------------------------------------------- INS

static func _handle_ins(state, side: String, kind: String, payload: Dictionary) -> Dictionary:
	var air_side := str(state.dz_side)
	if air_side == "":
		air_side = "allied"
	# DZ/LZ 放置是初设前置步，不要求当前已经进入 AIR_DROP 阶段。
	if kind in DZ_KINDS:
		var rechoose := kind == K_DZ_UNPLACE and str(state.dz_mode) == "historical" \
			and bool(state.setup_active)
		if not bool(state.dz_active) and not rechoose:
			return {"ok": false, "error": Proto.ERR_ILLEGAL,
				"detail": "当前不是 DZ/LZ 放置阶段"}
		if side != air_side:
			return {"ok": false, "error": Proto.ERR_WRONG_SEAT,
				"detail": "DZ/LZ 由%s放置" % state.side_name(air_side)}
		match kind:
			K_DZ_CHOOSE:
				if str(state.dz_mode) != "choice":
					return {"ok": false, "error": Proto.ERR_ILLEGAL,
						"detail": "本剧本不需要选择空降初设"}
				var choice := str(payload.get("choice", ""))
				if not state.dz_choose(choice):
					return {"ok": false, "error": Proto.ERR_ILLEGAL,
						"detail": "空降初设已经选过，不能改"}
				return {"ok": true, "last": {"kind": kind, "choice": choice}}
			K_DZ_PLACE:
				if str(state.dz_mode) == "choice":
					return {"ok": false, "error": Proto.ERR_ILLEGAL,
						"detail": "先选自由初设或历史初设"}
				var marker := str(payload.get("marker", ""))
				var hx := str(payload.get("hex", ""))
				var placed: Dictionary = state.dz_place(marker, hx)
				if not bool(placed.get("ok", false)):
					return {"ok": false, "error": Proto.ERR_ILLEGAL,
						"detail": str(placed.get("reason", "不能放在这里"))}
				return {"ok": true, "last": {"kind": kind, "marker": marker,
					"hex": hx, "result": placed}}
			K_DZ_UNPLACE:
				var marker_back := str(payload.get("marker", ""))
				var taken: Dictionary = state.dz_unplace(marker_back)
				if not bool(taken.get("ok", false)):
					return {"ok": false, "error": Proto.ERR_ILLEGAL,
						"detail": str(taken.get("reason", "不能收回这个 DZ/LZ"))}
				return {"ok": true, "last": {"kind": kind, "marker": marker_back,
					"hex": str(taken.get("hex", ""))}}
			K_DZ_HISTORICAL:
				if str(state.dz_mode) != "planned":
					return {"ok": false, "error": Proto.ERR_ILLEGAL,
						"detail": "当前不按历史格铺满 DZ/LZ"}
				var n: int = state.dz_place_historical()
				return {"ok": true, "last": {"kind": kind, "placed": n}}
			K_DZ_CONFIRM:
				if not state.dz_confirm():
					return {"ok": false, "error": Proto.ERR_ILLEGAL,
						"detail": "还有标记没有放置"}
				return {"ok": true, "last": {"kind": kind}}
	if int(state.phase) != GameState.Phase.AIR_DROP:
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "当前不是空降阶段"}
	if state.dz_active:
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "先完成 DZ/LZ 放置"}
	if side != air_side:
		return {"ok": false, "error": Proto.ERR_WRONG_SEAT,
			"detail": "空降由%s操作" % state.side_name(air_side)}
	if kind == K_DROP:
		var uid := str(payload.get("uid", ""))
		if uid == "":
			return {"ok": false, "error": Proto.ERR_BAD_PAYLOAD}
		var drop: Dictionary = state.airdrop_drop(uid)
		if not bool(drop.get("ok", false)):
			return {"ok": false, "error": Proto.ERR_ILLEGAL,
				"detail": str(drop.get("reason", "不能空降"))}
		return {"ok": true, "last": {"kind": K_DROP, "uid": uid, "result": drop}}
	if kind == K_ADJUST:
		var hx := str(payload.get("hex", ""))
		if hx == "":
			return {"ok": false, "error": Proto.ERR_BAD_PAYLOAD}
		var pend: Dictionary = state.airdrop_pending()
		var uid2 := str(pend.get("uid", ""))
		var adjust: Dictionary = state.airdrop_confirm_adjust(hx)
		if not bool(adjust.get("ok", false)):
			return {"ok": false, "error": Proto.ERR_ILLEGAL,
				"detail": str(adjust.get("reason", "不能落在高亮格"))}
		# airdrop_confirm_adjust 成功后会清空 pending，落子结果里没有 uid；
		# 调整前先从 pending 取，供界面显示是哪一枚落完。
		return {"ok": true, "last": {"kind": K_ADJUST, "uid": uid2, "result": adjust}}
	return {"ok": false, "error": Proto.ERR_UNKNOWN_KIND}


static func _view_ins(state, side: String, last: Dictionary) -> Dictionary:
	var air_side := str(state.dz_side)
	if air_side == "":
		air_side = "allied"
	var markers: Array = []
	for m in state.dz_markers:
		var marker: Dictionary = m
		markers.append({
			"id": str(marker.get("id", "")),
			"name": str(marker.get("name", "")),
			"nameZh": str(marker.get("nameZh", "")),
			"kind": str(marker.get("kind", "DZ")),
			"division": str(marker.get("division", "")),
			"image": str(marker.get("image", "")),
			"hex": str(marker.get("hex", "")),
		})
	var view := {
		"mode": Caps.AIR_INS_HISTORICAL,
		"noPoints": bool(state.air_no_points),
		"dzActive": bool(state.dz_active),
		"dzSide": str(state.dz_side),
		# INS 2.1 的 DZ/LZ 是盘面公开标记，双方都可见；只把放置/改选的
		# 私有状态（选中、点数、待定滑翔机等）留给空降方。公开侧不携带
		# historicalHex/historicalAlt，避免提前泄露尚未落下的方案。
		"markers": markers,
	}
	if side == air_side:
		view["markers"] = state.dz_markers.duplicate(true)
		view["dzMode"] = str(state.dz_mode)
		view["dzSelected"] = str(state.dz_selected)
		view["points"] = state.air_points.duplicate()
		view["spent"] = state.air_spent.duplicate()
		view["done"] = state.air_done.duplicate()
		view["gliderPending"] = state.air_glider_pending.duplicate(true)
		view["dropSelected"] = str(state.drop_selected)
		view["dzAltMarker"] = str(state.dz_alt_marker)
		view["dzAltOptions"] = state.dz_alt_options.duplicate()
		view["dzChoice"] = str(state.dz_choice)
	if not last.is_empty():
		var pub: Dictionary = last.duplicate(true)
		if side != air_side and pub.has("result") and pub["result"] is Dictionary:
			(pub["result"] as Dictionary).erase("options")
		# 标记本身公开，但“这一步是谁把哪枚放到哪格”的操作详情仍只给空降方；
		# 敌方只收到“这一步完成了没有”。
		if side != air_side and str(pub.get("kind", "")) in DZ_KINDS:
			pub.erase("marker")
			pub.erase("hex")
			pub.erase("placed")
			pub.erase("choice")
			if pub.has("result") and pub["result"] is Dictionary:
				(pub["result"] as Dictionary).erase("hex")
				(pub["result"] as Dictionary).erase("marker")
				(pub["result"] as Dictionary).erase("options")
		view["last"] = pub
	return view
