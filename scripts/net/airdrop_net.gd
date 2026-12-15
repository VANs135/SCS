class_name NetAirdrop
extends RefCounted

## 空降联机适配层：把不同作品的空降流程分开，不把 FJ 的空运规划
## 和 INS 的直接投送塞进同一个命令。
##
## 首版只实现 INS 5.4 的历史落点直接投送：
##   - 空投点、落点、散落、滑翔机修正都由裁判结算；
##   - DZ/LZ 标定、FJ 的 Ju-52 规划与防空/飘散应答暂不在此层处理。

const Caps = preload("res://scripts/net/net_caps.gd")
const Proto = preload("res://scripts/net/protocol.gd")

const K_DROP := "air_drop"
const K_ADJUST := "air_adjust"


static func mode(state) -> String:
	if state == null or state.profile == null:
		return Caps.AIR_NONE
	var work := str(state.profile.work_id)
	if Caps.air_mode(work) != Caps.AIR_INS_HISTORICAL:
		return Caps.AIR_NONE
	if not state.has_method("airdrop_enabled") or not state.airdrop_enabled():
		return Caps.AIR_NONE
	return Caps.AIR_INS_HISTORICAL


static func supports(kind: String) -> bool:
	return kind == K_DROP or kind == K_ADJUST


static func handle(state, side: String, kind: String, payload: Dictionary) -> Dictionary:
	if mode(state) != Caps.AIR_INS_HISTORICAL:
		return {"ok": false, "error": Proto.ERR_UNSUPPORTED,
			"detail": "本作品的空降流程尚未接入联机"}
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


static func view_for(state, side: String, last: Dictionary = {}) -> Dictionary:
	var m := mode(state)
	if m == "":
		return {}
	var air_side := str(state.dz_side)
	if air_side == "":
		air_side = "allied"
	var view := {
		"mode": m,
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