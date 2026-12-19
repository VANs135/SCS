extends SceneTree

## 联机客机提交待选答复后的窗口/去重回归：
## - 提交后回执未到（seq 未变、仍是旧待选）时，旧待选窗不能立刻重开，
##   否则玩家再点一次就带着旧 seq 提交，被裁判判“序号已过期”；
## - 收到新回执（seq 变化）后，即使同一待选 id 还要继续作答也要重开；
## - resync welcome 不改 seq，靠 welcome 计数变化重开同一待选；
## - 被拒（last_error 变化）后同一待选重新弹出，玩家可改选重试。
##
## 运行：godot --headless --path . --script tests/test_net_answer_resync.gd

const GAME_SCENE = preload("res://main.tscn")

var fails := 0


class FakeClient:
	extends RefCounted
	var seq := 1
	var last_error := ""
	var seat := "b"
	var side := "axis"
	var view: Dictionary = {}
	var decision: Dictionary = {}
	var welcome_count := 0

	func poll() -> void:
		pass


class FakeGuest:
	extends RefCounted
	var status := "ready"
	var seat := "b"
	var client = FakeClient.new()
	var answers: Array = []
	var submits: Array = []

	func poll() -> void:
		pass

	func answer(kind: String, choice: Dictionary) -> Dictionary:
		answers.append({"kind": kind, "choice": choice.duplicate(true)})
		return {"ok": true}

	func submit(kind: String, payload: Dictionary) -> Dictionary:
		submits.append({"kind": kind, "payload": payload.duplicate(true)})
		return {"ok": true}


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _show(app, fake, d: Dictionary) -> void:
	app._net_last_seq = int(fake.client.seq)
	app._net_last_decision_id = str(d.get("id", ""))
	app._net_decision_dirty = false
	fake.client.decision = d
	app._net_show_decision(d)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var app = GAME_SCENE.instantiate()
	app.work_id = "rostov-41"
	app.scenario_id = "2.2"
	var fake = FakeGuest.new()
	app.net_guest = fake
	app.game_mode = "NET"
	root.add_child(app)
	await process_frame
	await process_frame
	check("客机盘面载入", app.state != null, true)
	if app.state == null:
		quit(1)
		return
	app._net_last_seq = int(fake.client.seq)
	app._net_last_welcome = int(fake.client.welcome_count)

	var d1 := {"id": "p7-combat", "kind": "combat_loss", "mine": true,
		"owner": "axis", "stage": "def",
		"options": {"loss": 1, "retreat": 0, "units": [
			{"uid": "C004", "name": "3-5-6 Mot Inf", "capacity": 1}]}}
	_show(app, fake, d1)
	check("待选窗打开", app.choice_card.visible, true)
	app._net_toggle_count("C004", 1)
	app._net_commit_choice_loss()
	check("提交一次答复", fake.answers.size(), 1)
	check("提交后本地待选已清空", app._net_decision_data.is_empty(), true)
	check("提交后旧待选窗关闭", app.choice_card.visible, false)
	check("提交后保留去重标记", app._net_last_decision_id, "p7-combat")
	await process_frame
	await process_frame
	check("回执未到时不重开旧窗", app._net_decision_data.is_empty(), true)
	check("回执未到时不重开旧窗（面板）", app.choice_card.visible, false)

	# 收到新回执：新待选 id 不同 → 打开新窗。
	var d2 := {"id": "p7-adv", "kind": "advance", "mine": true, "owner": "axis",
		"options": {"units": [{"uid": "D1", "name": "Panzer A"}]}}
	fake.client.seq += 1
	fake.client.decision = d2
	app._net_poll()
	check("收到新回执后打开新待选", app._net_decision_id, "p7-adv")
	check("新待选窗数据就绪", app._net_decision_data.is_empty(), false)

	# 同一待选还要继续作答：提交后收到新回执（seq 变、id 同）→ 重新弹窗。
	app._net_answer({"units": ["D1"]})
	check("同一待选提交后关闭", app._net_decision_data.is_empty(), true)
	fake.client.seq += 1
	fake.client.decision = d2
	app._net_poll()
	check("新回执到达后同一待选重新弹出", app._net_decision_id, "p7-adv")
	check("同一待选重开数据就绪", app._net_decision_data.is_empty(), false)

	# 命令丢了：resync welcome（seq 不变、welcome_count 变）→ 同一待选重新弹出。
	app._net_answer({"units": ["D1"]})
	check("再次提交后关闭", app._net_decision_data.is_empty(), true)
	fake.client.welcome_count += 1
	fake.client.decision = d2
	app._net_poll()
	check("resync 后同一待选重新弹出", app._net_decision_id, "p7-adv")
	check("resync 重开数据就绪", app._net_decision_data.is_empty(), false)

	# 被拒：last_error 变化、seq 不变 → 同一待选重新弹出，玩家可改选重试。
	app._net_answer({"units": ["D1"]})
	check("被拒前已关闭", app._net_decision_data.is_empty(), true)
	fake.client.last_error = "局面序号已过期，需要补同步"
	fake.client.decision = d2
	app._net_poll()
	check("被拒后同一待选重新弹出", app._net_decision_id, "p7-adv")
	check("被拒后窗数据就绪", app._net_decision_data.is_empty(), false)

	print("RESULT fails=", fails)
	quit(0 if fails == 0 else 1)
