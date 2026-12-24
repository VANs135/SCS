extends SceneTree

## 私房清席后邀请凭证回归：
##  - 满员吊销后清席，必须返回一张全新可用邀请，旧邀请失效；
##  - 未满员清席也要轮换邀请，被清玩家不能拿旧邀请重新入席；
##  - 公开房清席不涉及邀请，仍可直接凭房号补位。

const ServiceScript = preload("res://scripts/net/lobby_service.gd")

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_1v1_full_kick()
	_test_4v4_partial_kick()
	_test_public_kick_unchanged()
	print("FAILS ", fails)
	quit(1 if fails > 0 else 0)


func _test_1v1_full_kick() -> void:
	var svc = ServiceScript.new()
	var cr: Dictionary = svc.create_room("房主", "rostov-41", "2.2", "digest-A", "axis",
		"私房 1V1 清席", false, 0, 1)
	check("私房 1V1 建房成功", bool(cr.get("ok", false)), true)
	var code := str((cr.get("room", {}) as Dictionary).get("code", ""))
	var host_token := str(cr.get("token", ""))
	var inv1 := str(svc.invite_for_host(host_token).get("inviteToken", ""))
	check("私房初始邀请存在", inv1 != "", true)
	var joined: Dictionary = svc.join_room(code, "对手", inv1, "digest-A")
	check("私房 1V1 凭邀请入席", bool(joined.get("ok", false)), true)
	var kicked: Dictionary = svc.kick_guest(host_token, "b")
	check("房主可清空坐满后的 b 席", bool(kicked.get("ok", false)), true)
	var inv2 := str(kicked.get("inviteToken", ""))
	check("满员清席回执带新邀请", inv2 != "", true)
	check("满员清席轮换邀请", inv2 != inv1, true)
	var old_join: Dictionary = svc.join_room(code, "旧邀请", inv1, "digest-A")
	check("清席后旧邀请失效", str(old_join.get("code", "")), "NEED_INVITE")
	var new_join: Dictionary = svc.join_room(code, "新对手", inv2, "digest-A")
	check("新邀请可补入原席位", bool(new_join.get("ok", false)), true)
	check("新对手落入 b 席", str(new_join.get("seat", "")), "b")


func _test_4v4_partial_kick() -> void:
	var svc = ServiceScript.new()
	var cr: Dictionary = svc.create_room("房主", "rostov-41", "2.2", "digest-A", "axis",
		"私房 4V4 清席", false, 0, 4)
	check("私房 4V4 建房成功", bool(cr.get("ok", false)), true)
	var code := str((cr.get("room", {}) as Dictionary).get("code", ""))
	var host_token := str(cr.get("token", ""))
	var inv1 := str(svc.invite_for_host(host_token).get("inviteToken", ""))
	var j1: Dictionary = svc.join_room(code, "对手", inv1, "digest-A")
	check("4V4 未满员时入席成功", bool(j1.get("ok", false)), true)
	var kicked: Dictionary = svc.kick_guest(host_token, str(j1.get("seat", "b")))
	check("4V4 未满员清席成功", bool(kicked.get("ok", false)), true)
	var inv2 := str(kicked.get("inviteToken", ""))
	check("未满员清席也轮换邀请", inv2 != "" and inv2 != inv1, true)
	var old_join: Dictionary = svc.join_room(code, "被清者", inv1, "digest-A")
	check("被清者拿旧邀请无法回席", str(old_join.get("code", "")), "NEED_INVITE")
	var new_join: Dictionary = svc.join_room(code, "替补", inv2, "digest-A")
	check("4V4 新邀请可补位", bool(new_join.get("ok", false)), true)


func _test_public_kick_unchanged() -> void:
	var svc = ServiceScript.new()
	var cr: Dictionary = svc.create_room("房主", "rostov-41", "2.2", "digest-A", "axis",
		"公开房清席", true, 0, 1)
	var code := str((cr.get("room", {}) as Dictionary).get("code", ""))
	var host_token := str(cr.get("token", ""))
	var j: Dictionary = svc.join_room(code, "对手", "", "digest-A")
	check("公开房直接入席", bool(j.get("ok", false)), true)
	var kicked: Dictionary = svc.kick_guest(host_token, "b")
	check("公开房清席成功", bool(kicked.get("ok", false)), true)
	check("公开房清席不返回私房邀请", str(kicked.get("inviteToken", "")), "")
	var j2: Dictionary = svc.join_room(code, "新对手", "", "digest-A")
	check("公开房清席后可凭房号补位", bool(j2.get("ok", false)), true)