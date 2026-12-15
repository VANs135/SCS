class_name NetAirdrop
extends RefCounted

## 空降联机适配层：把不同作品的空降流程分开，不把 FJ 的空运规划
## 和 INS 的直接投送塞进同一个命令。
##
## FJ 5.1：Ju-52 规划由轴心提交，结算后防空由盟军作答、飘散/地形损失由轴心作答；
## 裁判逐单推进，视图只把当前待选交给应作答的一方。
## INS 5.4：历史落点直接投送，空投点、落点、散落、滑翔机修正都由裁判结算。

const Caps = preload("res://scripts/net/net_caps.gd")
const Proto = preload("res://scripts/net/protocol.gd")

const K_DROP := "air_drop"
const K_ADJUST := "air_adjust"
const K_PLAN := "air_plan"
const K_PLAN_CANCEL := "air_plan_cancel"
const K_PLAN_HISTORICAL := "air_plan_historical"
const K_PLAN_RESOLVE := "air_plan_resolve"
const K_CHOICE := "air_choice"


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
	return kind in [K_DROP, K_ADJUST, K_PLAN, K_PLAN_CANCEL,
		K_PLAN_HISTORICAL, K_PLAN_RESOLVE, K_CHOICE]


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
	if kind != K_CHOICE or mode(state) != Caps.AIR_FJ_PLANNING:
		return false
	var c = state.airdrop_mod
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


static func _handle_fj(state, side: String, kind: String, payload: Dictionary) -> Dictionary:
	if int(state.phase) != GameState.Phase.AIR_DROP:
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "当前不是空降阶段"}
	var c = state.airdrop_mod
	if c == null:
		return {"ok": false, "error": Proto.ERR_UNSUPPORTED,
			"detail": "本剧本没有 FJ 空运规划器"}
	var l: Dictionary = c._ledger()
	var stage := str(l.get("stage", "closed"))
	match kind:
		K_PLAN:
			if side != "axis":
				return {"ok": false, "error": Proto.ERR_WRONG_SEAT,
					"detail": "FJ 空运由轴心规划"}
			if stage != "planning":
				return {"ok": false, "error": Proto.ERR_ILLEGAL,
					"detail": "当前不在空运规划阶段"}
			var uid := str(payload.get("uid", ""))
			var hx := str(payload.get("hex", ""))
			var choice := str(payload.get("choice", ""))
			var queued: Dictionary = c.queue_order(uid, hx, choice)
			if not bool(queued.get("ok", false)):
				return {"ok": false, "error": Proto.ERR_ILLEGAL,
					"detail": str(queued.get("reason", "不能安排这枚算子"))}
			return {"ok": true, "last": {"kind": K_PLAN, "uid": uid, "hex": hx}}
		K_PLAN_CANCEL:
			if side != "axis":
				return {"ok": false, "error": Proto.ERR_WRONG_SEAT,
					"detail": "FJ 空运由轴心规划"}
			var cancel_uid := str(payload.get("uid", ""))
			if not c.cancel_order(cancel_uid):
				return {"ok": false, "error": Proto.ERR_ILLEGAL,
					"detail": "这枚算子没有可取消的安排"}
			return {"ok": true, "last": {"kind": K_PLAN_CANCEL, "uid": cancel_uid}}
		K_PLAN_HISTORICAL:
			if side != "axis":
				return {"ok": false, "error": Proto.ERR_WRONG_SEAT,
					"detail": "FJ 空运由轴心规划"}
			if stage != "planning":
				return {"ok": false, "error": Proto.ERR_ILLEGAL,
					"detail": "当前不在空运规划阶段"}
			var count: int = c.queue_historical()
			if count <= 0:
				return {"ok": false, "error": Proto.ERR_ILLEGAL,
					"detail": "没有可用的历史落点"}
			return {"ok": true, "last": {"kind": K_PLAN_HISTORICAL, "count": count}}
		K_PLAN_RESOLVE:
			if side != "axis":
				return {"ok": false, "error": Proto.ERR_WRONG_SEAT,
					"detail": "FJ 空运由轴心结算"}
			if not c.resolve_orders():
				return {"ok": false, "error": Proto.ERR_ILLEGAL,
					"detail": "没有可结算的空中入场"}
			return {"ok": true, "last": {"kind": K_PLAN_RESOLVE}}
		K_CHOICE:
			var pending: Dictionary = c.controls().get("pending", {})
			if pending.is_empty():
				return {"ok": false, "error": Proto.ERR_ILLEGAL,
					"detail": "当前没有待结算的选择"}
			var owner := _fj_pending_owner(pending)
			if side != owner:
				return {"ok": false, "error": Proto.ERR_WRONG_SEAT,
					"detail": "这次待选由%s作答" % state.side_name(owner)}
			var picked: Dictionary = c.confirm_choice(str(payload.get("choice", "")))
			if not bool(picked.get("ok", false)):
				return {"ok": false, "error": Proto.ERR_ILLEGAL,
					"detail": str(picked.get("reason", "不能这样选择"))}
			return {"ok": true, "last": {"kind": K_CHOICE}}
	return {"ok": false, "error": Proto.ERR_UNKNOWN_KIND}


static func _view_fj(state, side: String, last: Dictionary) -> Dictionary:
	var c = state.airdrop_mod
	if c == null:
		return {"mode": Caps.AIR_FJ_PLANNING}
	var full: Dictionary = c._ledger().duplicate(true)
	var view := {"mode": Caps.AIR_FJ_PLANNING}
	if side == "axis":
		# 轴心是规划方，需要订单、Ju-52 余量、待选和阶段；只给轴心本机。
		# 但盟军防空待选不能夹在轴心账本里：否则轴心窗口会显示对手的
		# 防空炮/高亮格/点数，既误导操作也泄露防守选择。
		var own := full.duplicate(true)
		var ahead: Dictionary = own.get("pending", {})
		if not ahead.is_empty() and _fj_pending_owner(ahead) != "axis":
			own["pending"] = {}
		view["ledger"] = own
		view["dropSelected"] = str(state.drop_selected)
	else:
		# 盟军只拿公开损耗和轮到自己作答的防空待选，不看轴心的预定落点。
		# 但账本必须保留 FJ 规划器要读的键，否则盟军本机 controls() 会取空键报错。
		var pub := {
			"turn": int(full.get("turn", 0)),
			"stage": str(full.get("stage", "closed")),
			"remaining": int(full.get("remaining", 0)),
			"flown": int(full.get("flown", 0)),
			"lost": int(full.get("lost", 0)),
			"wrecks": {},
			"heads": {},
			"destroyedHeads": {},
			"damage": {},
			"attempted": {},
			"orders": {},
			"pending": {},
		}
		var pending: Dictionary = full.get("pending", {})
		if not pending.is_empty() and _fj_pending_owner(pending) == side:
			pub["pending"] = pending.duplicate(true)
		view["ledger"] = pub
	if side == "axis" and not last.is_empty():
		view["last"] = last.duplicate(true)
	return view


# ---------------------------------------------------------------- INS

static func _handle_ins(state, side: String, kind: String, payload: Dictionary) -> Dictionary:
	if int(state.phase) != GameState.Phase.AIR_DROP:
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "当前不是空降阶段"}
	if state.dz_active:
		return {"ok": false, "error": Proto.ERR_ILLEGAL, "detail": "先完成 DZ/LZ 标定"}
	var air_side := str(state.dz_side)
	if air_side == "":
		air_side = "allied"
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
	var view := {
		"mode": Caps.AIR_INS_HISTORICAL,
		"noPoints": bool(state.air_no_points),
		"dzActive": bool(state.dz_active),
		"dzSide": str(state.dz_side),
	}
	if side == air_side:
		view["markers"] = state.dz_markers.duplicate(true)
		view["points"] = state.air_points.duplicate()
		view["spent"] = state.air_spent.duplicate()
		view["done"] = state.air_done.duplicate()
		view["gliderPending"] = state.air_glider_pending.duplicate(true)
		view["dropSelected"] = str(state.drop_selected)
	if not last.is_empty():
		var pub: Dictionary = last.duplicate(true)
		if side != air_side and pub.get("result", {}) is Dictionary:
			(pub["result"] as Dictionary).erase("options")
		view["last"] = pub
	return view