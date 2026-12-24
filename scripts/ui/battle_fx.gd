class_name BattleFx
extends Control
## 战斗/行军特效力层：挂在 BoardView 上，盖在盘面与算子之上。
## 视觉与音效按「E:\Project_SCS\美工\战斗特效_预览」验收版原样移植；
## 所有场景都由实际结算信号触发一次，播放期间不改游戏状态。

const TAU := PI * 2.0
const DUR := {
	"para": 4.35, "glider": 3.85, "fire": 2.35, "arty": 4.1,
	"stuka": 6.75, "he111": 7.15, "ju88": 6.45, "ju52land": 6.9, "seaplane": 6.9,
	"fokker_cv": 6.8, "fokker_cx": 6.6, "fokker_tv": 6.9, "blenheim": 6.8, "fokker_dxxi": 5.4,
	"rocket": 5.4, "heavy": 5.65, "insair": 4.5, "rosair": 4.6, "afbair": 4.4,
	"aa1": 5.9, "aa2": 6.2, "aa3": 6.3,
	"shipaa": 6.3, "shipgun": 6.6, "shatter": 1.45,
	"arrive": 1.15, "advance": 0.95,
	"offmap_arty": 5.2,
}
const AIR_TEX := {
	"ju87": "res://assets/fx/aircraft/ju87.png",
	"he111": "res://assets/fx/aircraft/he111.png",
	"ju88": "res://assets/fx/aircraft/ju88.png",
	"ju52": "res://assets/fx/aircraft/ju52.png",
	"he59": "res://assets/fx/aircraft/he59.png",
	"dfs230": "res://assets/fx/aircraft/dfs230.png",
	"bf109": "res://assets/fx/aircraft/bf109.png",
	"il2": "res://assets/fx/aircraft/il2.png",
	"typhoon": "res://assets/fx/aircraft/typhoon.png",
	"p47": "res://assets/fx/aircraft/p47.png",
	"fokker_cv": "res://assets/fx/aircraft/fokker_cv.png",
	"fokker_cx": "res://assets/fx/aircraft/fokker_cx.png",
	"fokker_dxxi": "res://assets/fx/aircraft/fokker_dxxi.png",
	"fokker_tv": "res://assets/fx/aircraft/fokker_tv.png",
	"blenheim": "res://assets/fx/aircraft/blenheim.png",
}
const MAX_SCENES := 24

var board
var audio: BattleAudio
var _scenes: Array = []
var _pending_elim: Array = []
var _para_aa_seen: Dictionary = {}
var _tex: Dictionary = {}
var _rng := RandomNumberGenerator.new()
var _seq := 0
var _march: Dictionary = {}
var _march_t := 0.0
var _march_audio: Dictionary = {}
var _march_audio_t := 0.0
var _last_center := Vector2.ZERO
var _last_scale := 1.0


func setup(owner_board) -> void:
	board = owner_board
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_rng.randomize()
	if audio == null:
		audio = BattleAudio.new()
		audio.name = "BattleAudio"
		add_child(audio)
	set_process(false)


func reset() -> void:
	for s in _scenes:
		_cleanup_scene(s)
	_scenes.clear()
	_pending_elim.clear()
	_para_aa_seen.clear()
	_march.clear()
	_march_t = 0.0
	if audio != null:
		audio.stop_all()
	set_process(false)
	queue_redraw()


func _k() -> float:
	if board == null:
		return 1.0
	return clampf(board._hex_r() * board._scale() / 51.5, 0.32, 4.0)


func _r() -> float:
	if board == null:
		return 51.5
	return float(board._hex_r()) * float(board._scale())


func _hc(hx: String) -> Vector2:
	if board == null or hx == "" or not board.state.hexes.has(hx):
		return Vector2.ZERO
	return board._hex_center(hx)


func _air_tex(key: String) -> Texture2D:
	if _tex.has(key):
		return _tex[key]
	var path: String = AIR_TEX.get(key, "")
	var t: Texture2D = load(path) if path != "" and ResourceLoader.exists(path) else null
	_tex[key] = t
	return t


func _unit_tex(uid: String) -> Texture2D:
	if board != null and uid != "":
		return board._unit_texture(uid)
	return null


# ---------------------------------------------------------------- 触发入口
func trigger_landing(mode: String, hx: String, uid: String) -> void:
	if board == null or not board.state.hexes.has(hx):
		return
	# 伞兵在防空结算时已经演过一轮“在火网中飘落”，真正落地时只补一个落点收束，
	# 不再重播整段伞降。
	if mode == "para" and _para_aa_seen.has(uid):
		_add_scene("arrive", {"hx": hx, "uid": uid, "hide_hx": hx, "hide_until": 0.36})
		return
	var kind := "para"
	var hide_until := 2.92
	if mode == "glider":
		kind = "glider"
		# 算子弹出动效止于 pop_at(2.38)+0.42=2.80，盘面真算子等弹出收束后再显示，避免重影。
		hide_until = 2.80
	elif mode == "sea":
		# FJ 2.4 水上飞机机降：德军 He 59 双浮筒水上飞机降落在水面上并卸下步兵排。
		kind = "seaplane"
		hide_until = 4.35
	elif mode == "ju52" or mode == "land":
		kind = "ju52land"
		# 卸员弹出 stop(4.05)-0.12=3.93 起，0.42s 后收束；盘面算子到 4.35 再出现。
		hide_until = 4.35
	_add_scene(kind, {"hx": hx, "uid": uid, "hide_hx": hx, "hide_until": hide_until})


## 战后挺进：算子贴图从原格滑入目标格，带扬尘、速度线和落点冲击环。
func trigger_advance(payload: Dictionary) -> void:
	var uid := str(payload.get("uid", ""))
	var to_hx := str(payload.get("to", ""))
	var from_hx := str(payload.get("from", ""))
	if board == null or uid == "" or from_hx == "" or to_hx == "":
		return
	if not board.state.hexes.has(from_hx) or not board.state.hexes.has(to_hx):
		return
	# 同一单位多格连续挺进时依次播放。
	var delay := 0.0
	for sc in _scenes:
		if str(sc.get("kind", "")) == "advance" and str(sc.get("uid", "")) == uid \
				and str(sc.get("hx", "")) == from_hx:
			delay = maxf(delay, float(sc.get("delay", 0.0)) + ADV_TRAVEL)
	_add_scene("advance", {"hx": to_hx, "from_hx": from_hx, "uid": uid,
		"delay": delay, "hide_until": ADV_TRAVEL, "cat": _march_category(uid)})


const ADV_TRAVEL := 0.56


func on_march_start(uid: String, path: Array) -> void:
	_stop_march_audio()
	var cat0: String = _march_category(uid)
	_march = {"uid": uid, "path": path.duplicate(), "cat": cat0, "cued": {}, "horn2": false}
	_march_t = 0.0
	# 步兵脚步持续循环到行军结束；舰船/自行车保留固定时长给两声笛/两短铃。
	_march_audio = {"cat": cat0, "cued": {}, "dur": 4.9 if cat0 == "ship" else (0.85 if cat0 == "bike" else (60.0 if cat0 == "inf" else 0.45))}
	_march_audio_t = 0.0
	if board != null and board.state != null and board.state.is_alive(uid):
		var mh := str(board.state.unit_state[uid].get("hex", ""))
		if mh != "":
			_last_center = _hc(mh)
	var cat: String = _march.get("cat", "inf")
	if cat == "ship":
		audio.start_loop("march", 32, 0.55)
	elif cat == "bike":
		audio.start_loop("march", 4, 0.78)
	elif cat == "tank":
		audio.start_loop("march_eng", 5, 0.60)
		audio.start_loop("march_trk", 6, 0.80)
	else:
		# 纯军靴走路循环，随行军持续播放。
		audio.start_loop("march", 35, 0.95)
	_ensure_process()


func on_march_end() -> void:
	# 视觉行军立即收束；声音保留一小段尾音，避免短程移动只响一瞬就断掉（舰船两声笛/车铃两短声）。
	if not _march.is_empty():
		_march.clear()
		_march_t = 0.0
	if not _march_audio.is_empty() and str(_march_audio.get("cat", "")) == "inf":
		# 至少让一次迈步完整响完，长距离行军则走完后再收尾淡出。
		_march_audio["dur"] = maxf(_march_audio_t + 0.14, 0.85)
	if board != null and board.state != null:
		_draw_queue_restart()
	queue_redraw()


func _draw_queue_restart() -> void:
	if board != null:
		board.queue_redraw()


func _stop_march_audio(fade: float = 0.0) -> void:
	_march_audio.clear()
	_march_audio_t = 0.0
	if audio == null:
		return
	audio.stop_loop("march", fade)
	audio.stop_loop("march_eng", fade)
	audio.stop_loop("march_trk", fade)


func _march_category(uid: String) -> String:
	if board == null or board.state == null:
		return "inf"
	var cls := str(board.state.unit_class(uid))
	if cls == "ship":
		return "ship"
	var def: Dictionary = board.state.unit_def(uid)
	var text := (str(def.get("name", "")) + " " + str(def.get("type", "")) + " " + str(def.get("kind", ""))).to_lower()
	if def.get("bicycle", false) or text.contains("bicycl") or text.contains("bike") or text.contains("radfahr") or text.contains("自行车"):
		return "bike"
	var caps: Dictionary = def.get("capabilities", {}) if def.get("capabilities", {}) is Dictionary else {}
	var caps_arr: Array = def.get("capabilities", []) if def.get("capabilities", []) is Array else []
	if cls in ["armor", "recon_armor", "tank", "train", "transport"] or cls.contains("armor") or cls.contains("motor") or cls.contains("mechan") or text.contains("tank") or text.contains("panzer") or text.contains("sherman") or text.contains("motor") or bool(caps.get("motorized", false)) or bool(def.get("motorized", false)) or bool(def.get("mechanized", false)):
		return "tank"
	# INS 把装甲车/侦察车也归在 recon 类：机械化侦察（可进击或 MA≥12）按车辆引擎，
	# 徒步侦察（如 MA6 的 KG Becker / v.d.H）仍保留军靴脚步。
	if cls == "recon" and (caps_arr.has("exploit_capable") or int(def.get("movement", 0)) >= 12):
		return "tank"
	return "inf"


func _work_key() -> String:
	if board == null or board.state == null or board.state.profile == null:
		return ""
	var w := str(board.state.profile.work_id).to_lower()
	if w == "ins" or w.contains("snow") or w.contains("never"):
		return "ins"
	if w == "rostov" or w.contains("rostov"):
		return "rostov"
	if w == "afb" or w.contains("barbarossa") or w.contains("autumn"):
		return "afb"
	if w == "fj" or w.contains("fallschirm"):
		return "fj"
	return w


func trigger_combat(payload: Dictionary) -> void:
	var target := str(payload.get("target", ""))
	if target == "":
		return
	var ids: Array = payload.get("attacker_ids", [])
	if ids.is_empty():
		ids = payload.get("attackers", [])
	var from_hexes: Array = []
	var lead := ""
	for uid in ids:
		if not board.state.is_alive(str(uid)):
			continue
		var hx := str(board.state.unit_state[uid].get("hex", ""))
		if hx == "" or not board.state.hexes.has(hx):
			continue
		if lead == "":
			lead = hx
		if not from_hexes.has(hx):
			from_hexes.append(hx)
	_add_scene("fire", {"hx": target, "from_hx": lead, "from_hexes": from_hexes, "payload": payload})


func trigger_barrage(payload: Dictionary) -> void:
	var uid := str(payload.get("uid", ""))
	var target := str(payload.get("target", ""))
	var offmap := bool(payload.get("offmap", false))
	if target == "" or board == null or (not offmap and not board.state.is_alive(uid)):
		return
	if offmap:
		# INS-2.5 场外炮兵：炮台不在盘上，统一从地图左侧边缘的炮兵阵地开火。
		var osc := _add_scene("offmap_arty", {"hx": target, "uid": uid, "payload": payload,
			"group": str(payload.get("group", "")), "side": str(payload.get("side", ""))})
		if not _pending_elim.is_empty():
			_flush_elim(target, _impact_at(osc), false)
		return
	var def: Dictionary = board.state.unit_def(uid)
	var cls := str(board.state.unit_class(uid))
	var name_l := str(def.get("name", "")).to_lower()
	var work := _work_key()
	var rating := int(payload.get("rating", board.state.effective_barrage(uid)))
	var from_hx := str(board.state.unit_state[uid].get("hex", ""))
	var kind := "arty"
	if cls == "ship":
		kind = "shipgun"
	elif name_l.contains("rocket") or name_l.contains("nebel") or name_l.contains("rkt"):
		kind = "rocket"
	elif work == "ins" and rating >= 4:
		kind = "heavy"
	var sc := _add_scene(kind, {"hx": target, "from_hx": from_hx, "uid": uid, "payload": payload})
	if not _pending_elim.is_empty():
		_flush_elim(target, _impact_at(sc), false)


func trigger_air(payload: Dictionary) -> void:
	var target := str(payload.get("target", ""))
	if target == "":
		return
	var work := _work_key()
	var side := str(payload.get("side", ""))
	var res: Dictionary = payload.get("result", {}) if payload.get("result", {}) is Dictionary else {}
	var breakdown := bool(res.get("breakdown", false))
	var kind := "afbair"
	var plane := "bf109"
	if work == "ins":
		kind = "insair"
		if side == "german" or side == "axis":
			plane = "bf109"
		else:
			# INS 英美空袭机种随机：台风火箭攻击或 P-47 双机投弹。
			plane = "p47" if _rng.randf() < 0.5 else "typhoon"
	elif work == "rostov":
		kind = "rosair"
		plane = "il2" if side != "axis" and side != "german" else "bf109"
	else:
		kind = "afbair"
		plane = "il2" if side == "soviet" or side == "allied" else "bf109"
	var asc := _add_scene(kind, {"hx": target, "payload": payload, "plane": plane, "work": work, "breakdown": breakdown})
	if not _pending_elim.is_empty():
		_flush_elim(target, _impact_at(asc), false)


func trigger_air_batch_fj(payload: Dictionary) -> void:
	var orders: Array = payload.get("orders", [])
	var n := 0
	var per_hex: Dictionary = {}
	for order in orders:
		var hx := str(order.get("hex", ""))
		if hx == "" or not board.state.hexes.has(hx):
			continue
		var kind := _fj_fx_kind(str(order.get("kind", "Ju-87b")))
		var cfg := _fj_cfg(kind)
		# 斯图卡走独立的三机编队绘制（_draw_stuka），不在通用 cfg 表里。
		var plane := "ju87" if kind == "stuka" else str(cfg["plane"])
		# 同一目标格有多架飞机时按机种逐架排队播放，避免斯图卡与水平轰炸机叠在一起。
		var q := int(per_hex.get(hx, 0))
		per_hex[hx] = q + 1
		var delay := float(q) * maxf(0.8, float(DUR.get(kind, 5.0)) - 0.15) + float(n) * 0.22
		var fsc := _add_scene(kind, {"hx": hx, "payload": {"side": str(payload.get("side", ""))},
			"plane": plane, "delay": delay, "single_flight": true, "uid": str(order.get("uid", ""))})
		var impact_at := _impact_at(fsc)
		_flush_elim(hx, delay + impact_at, false)
		n += 1
	if not _pending_elim.is_empty():
		_flush_elim("", 2.45, true)


func _flush_elim(hx: String, delay: float, flush_all: bool) -> void:
	var keep: Array = []
	for e in _pending_elim:
		if flush_all or str(e.get("hex", "")) == hx:
			_add_scene("shatter", {"hx": str(e.get("hex", "")), "uid": str(e.get("uid", "")),
				"side": str(e.get("side", "")), "payload": e, "delay": delay})
		else:
			keep.append(e)
	_pending_elim = keep


func trigger_eliminated(payload: Dictionary) -> void:
	var hx := str(payload.get("hex", ""))
	if hx == "" or board == null or not board.state.hexes.has(hx):
		return
	var cause := str(payload.get("cause", ""))
	if cause == "barrage" or cause == "air_strike":
		_pending_elim.append(payload.duplicate())
		if _pending_elim.size() > 24:
			_pending_elim.pop_front()
		return
	# 默认立即破裂：己方进攻单位的损失发生在自己的格子里，没有落在它头上的动画，
	# 必须马上播放；只有己方格上确实有正在播放的打击动画时，才等到弹着瞬间。
	var delay := 0.0
	for sc in _scenes:
		if str(sc.get("hx", "")) != hx or str(sc.get("kind", "")) == "shatter":
			continue
		# 进攻方自身损失（即使同格交火）不等待对方格上的开火动画，立即破裂。
		if str(sc.get("kind", "")) == "fire":
			var pl: Dictionary = sc.get("payload", {}) if sc.get("payload", {}) is Dictionary else {}
			var atk_ids: Array = pl.get("attacker_ids", []) if pl.get("attacker_ids", []) is Array else []
			if atk_ids.has(str(payload.get("uid", ""))):
				delay = 0.0
				break
		# 按该场景当前进度计算距离命中还有多久，避免场景已过半还从头等一遍。
		delay = maxf(0.0, float(sc.get("delay", 0.0)) + _impact_at(sc) - float(sc.get("t", 0.0)))
		break
	_add_scene("shatter", {"hx": hx, "uid": str(payload.get("uid", "")),
		"side": str(payload.get("side", "")), "payload": payload, "delay": delay})


func trigger_aa(payload: Dictionary) -> void:
	# 防空只保留三档：1 机枪 / 2 小口径 / 3 中口径。先按“开火单位自身档位”
	# 分组，每个档位一条特效，同档多门炮在各自位置轮流出膛。
	var hx := str(payload.get("target", ""))
	var rating := clampi(int(payload.get("rating", 1)), 1, 3)
	var target_kind := str(payload.get("target_kind", ""))
	var target_img := str(payload.get("target_image", ""))
	var target_uid := str(payload.get("target_uid", ""))
	var target_mode := str(payload.get("target_mode", ""))
	var target_model := str(payload.get("target_model", ""))
	var survives := bool(payload.get("target_survives", true))
	var slot := Vector3.ZERO
	if target_img != "" and board != null:
		if target_kind == "air":
			slot = _marker_slot(board.air_orders, hx, target_img, true)
		else:
			slot = _marker_slot(board.para_markers, hx, target_img, false)
	if slot.z <= 0.0:
		slot = Vector3(0.0, 0.0, 0.95)
	# 找同一目标正在播放的轰炸 / 机降场景：防空火力直接跟着那架飞机打。
	var link_kind := ""
	var link_delay := 0.0
	if target_uid != "" and board != null:
		for sc0 in _scenes:
			if str(sc0.get("uid", "")) == target_uid and str(sc0.get("hx", "")) == hx \
					and str(sc0.get("kind", "")) in ["stuka", "he111", "ju88", "ju52land",
					"fokker_cv", "fokker_cx", "fokker_tv", "blenheim", "fokker_dxxi"]:
				link_kind = str(sc0.get("kind", ""))
				link_delay = maxf(0.0, float(sc0.get("delay", 0.0)))
				break
	var self_para := false
	var self_fly := false
	var fly_kind := ""
	if link_kind == "" and target_uid != "":
		if target_kind == "para" and target_mode == "para":
			self_para = true
		elif target_kind == "air" and not survives and target_model != "":
			self_fly = true
			fly_kind = _fj_plane_kind(target_model)
	var base := {"hx": hx, "payload": payload, "target_kind": target_kind,
		"target_image": target_img, "slot": slot, "target_uid": target_uid,
		"target_mode": target_mode, "target_model": target_model,
		"target_survives": survives, "link_kind": link_kind,
		"self_para": self_para, "self_fly": self_fly, "fly_kind": fly_kind,
		"delay": link_delay}
	if self_para:
		_para_aa_seen[target_uid] = true
		var pseed: int = 4100 + _seq * 37 + absi(target_uid.hash()) % 97
		var drop := _make_para_drop(hx, pseed)
		drop["landAt"] = 2.86 + _rng.randf() * 0.24
		base["para_drop"] = drop
		base["para_seed"] = pseed
	var gun_infos: Array = payload.get("guns", [])
	var groups := {}
	for g in gun_infos:
		if not (g is Dictionary):
			continue
		var ghx := str(g.get("hex", ""))
		if ghx == "":
			continue
		var gr := clampi(int(g.get("rating", 1)), 1, 3)
		var is_ship := bool(g.get("ship", false))
		var gkind := "shipaa" if is_ship else "aa%d" % gr
		var key := "%s|%d" % [gkind, gr]
		if not groups.has(key):
			groups[key] = {"kind": gkind, "tier": gr, "ship": is_ship, "hexes": []}
		if not (groups[key]["hexes"] as Array).has(ghx):
			(groups[key]["hexes"] as Array).append(ghx)
	if not groups.is_empty():
		var first := true
		for key in groups:
			var grp: Dictionary = groups[key]
			var hs: Array = grp["hexes"]
			var sc: Dictionary = base.duplicate()
			sc["gun_hexes"] = [] if bool(grp["ship"]) else hs
			sc["ship_hexes"] = hs if bool(grp["ship"]) else []
			sc["rating"] = int(grp["tier"])
			sc["tier"] = int(grp["tier"])
			sc["para_owner"] = self_para and first
			sc["fly_owner"] = self_fly and first
			first = false
			_add_scene(str(grp["kind"]), sc)
		return
	# 兼容未带 guns 的旧载荷：整体按聚合评级走一档。
	var ships: Array = payload.get("ship_hexes", [])
	var kind := "shipaa" if not ships.is_empty() else "aa%d" % rating
	var fb: Dictionary = base.duplicate()
	fb["gun_hexes"] = payload.get("gun_hexes", [])
	fb["ship_hexes"] = ships
	fb["rating"] = rating
	fb["tier"] = rating
	fb["para_owner"] = self_para
	fb["fly_owner"] = self_fly
	_add_scene(kind, fb)


func _fj_fx_kind(model: String) -> String:
	var norm := model.to_lower().replace("-", "").replace("_", "").replace(" ", "")
	if norm == "cv" or norm.contains("fokkercv") or norm.contains("c.v"):
		return "fokker_cv"
	if norm == "cx" or norm.contains("fokkercx") or norm.contains("c.x"):
		return "fokker_cx"
	if norm.contains("dxxi") or norm.contains("d.xxi"):
		return "fokker_dxxi"
	if norm == "tv" or norm.contains("fokkertv") or norm.contains("t.v"):
		return "fokker_tv"
	if norm.contains("blenheim"):
		return "blenheim"
	if norm.contains("he111"):
		return "he111"
	if norm.contains("ju88"):
		return "ju88"
	if norm.contains("ju87") or norm.contains("stuka"):
		return "stuka"
	return "stuka"


func _fj_plane_kind(model: String) -> String:
	return _fj_fx_kind(model)


func _fj_cfg(kind: String) -> Dictionary:
	# 所有偏移量按盘面单位半径 r 为 51.5 的设计尺度写，绘制时乘 k。
	# bombs=0 且 strafe=true 为纯扫射；bombs>0 且 strafe=true 为扫射+投弹；
	# bombs>1 时投下一串沿航向排开的炸弹（德军 5 点机 5/6 发，英军 4 点机 3 发）。
	match kind:
		"fokker_cv":
			return {"plane": "fokker_cv", "pass": 5.4, "start": Vector2(-640, -170), "end": Vector2(640, 90),
				"width": 212.0, "drop": 0.0, "flight": 0.0, "bombs": 0, "boom": 0.0, "scorch": 0.0,
				"strafe": true, "strafe_t": 1.45, "strafe_gap": 0.15, "strafe_n": 7, "engines": 1}
		"fokker_cx":
			return {"plane": "fokker_cx", "pass": 5.4, "start": Vector2(660, -190), "end": Vector2(-660, 110),
				"width": 222.0, "drop": 0.0, "flight": 0.0, "bombs": 0, "boom": 0.0, "scorch": 0.0,
				"strafe": true, "strafe_t": 1.40, "strafe_gap": 0.15, "strafe_n": 7, "engines": 1}
		"fokker_tv":
			return {"plane": "fokker_tv", "pass": 5.9, "start": Vector2(-780, -250), "end": Vector2(780, 170),
				"width": 238.0, "drop": 2.55, "flight": 1.45, "bombs": 1, "boom": 1.28, "scorch": 0.92,
				"strafe": true, "strafe_t": 1.55, "strafe_gap": 0.15, "strafe_n": 5, "engines": 2}
		"blenheim":
			return {"plane": "blenheim", "pass": 5.6, "start": Vector2(780, -270), "end": Vector2(-780, 160),
				"width": 230.0, "drop": 2.32, "flight": 1.32, "bombs": 3, "boom": 1.08, "scorch": 0.95, "engines": 2}
		"fokker_dxxi":
			return {"plane": "fokker_dxxi", "pass": 4.7, "start": Vector2(-700, -360), "end": Vector2(700, 330),
				"width": 175.0, "drop": 0.0, "flight": 0.0, "bombs": 0, "boom": 0.0, "scorch": 0.0,
				"strafe": true, "strafe_t": 1.10, "strafe_gap": 0.15, "strafe_n": 6, "engines": 1}
		"ju88":
			return {"plane": "ju88", "pass": 5.6, "start": Vector2(760, -260), "end": Vector2(-760, 90),
				"width": 210.0, "drop": 1.75, "flight": 1.55, "bombs": 5, "boom": 1.16, "scorch": 0.90, "engines": 2}
		"he111":
			return {"plane": "he111", "pass": 5.8, "start": Vector2(-760, -230), "end": Vector2(760, 250),
				"width": 232.0, "drop": 1.55, "flight": 1.80, "bombs": 6, "boom": 1.22, "scorch": 0.95, "engines": 2}
	return {}


func _fj_impact_t(kind: String) -> float:
	var cfg := _fj_cfg(kind)
	if cfg.is_empty():
		return 4.20 if kind == "stuka" else 3.9
	var bombs := int(cfg.get("bombs", 0))
	if bombs > 0:
		# 多枚水平弹串用落在目标格中心位置的中间那枚作为“打到算子”的时刻，
		# 而不是整串投完后才破裂。
		var n := maxi(1, bombs)
		var mid_b := float((n - 1) >> 1)
		return float(cfg["drop"]) + float(cfg["flight"]) + (0.16 * mid_b if n > 1 else 0.0)
	if bool(cfg.get("strafe", false)):
		# 纯扫射：第一发子弹到达目标格的时刻。
		return float(cfg["strafe_t"]) + 0.11
	return 3.9


## 场景动画真正打到目标格内算子上的相对时刻（秒，从该场景开始播放算起）。
func _impact_at(s: Dictionary) -> float:
	if s.is_empty():
		return 0.0
	var kind := str(s.get("kind", ""))
	match kind:
		"fire": return 0.36
		"arty": return 1.60
		"offmap_arty": return 1.60
		"rocket": return 1.82
		"heavy": return 1.75
		"shipgun": return 2.25
		"stuka": return 4.20
		"he111", "ju88", "fokker_cv", "fokker_cx", "fokker_dxxi", "fokker_tv", "blenheim":
			return _fj_impact_t(kind)
		"insair", "rosair", "afbair":
			return _air_scene_impact(s)
	return 0.0


func _air_scene_impact(s: Dictionary) -> float:
	_build_air(s)
	var best := 0.0
	var has := false
	for it in s.get("impacts", []):
		var at := float((it as Dictionary).get("at", 0.0))
		if not has or at < best:
			best = at
			has = true
	if has:
		return best
	# 拆分空袭等纯扫射场景：按第一发扫射命中时刻。
	for st in s.get("strafes", []):
		var d: Dictionary = st
		var hit := float(d.get("at", 0.0)) + float(d.get("flight", 0.09))
		if not has or hit < best:
			best = hit
			has = true
	return best


func _fj_cues(kind: String) -> Array:
	var cfg := _fj_cfg(kind)
	if cfg.is_empty():
		return []
	var bombs := int(cfg.get("bombs", 0))
	var has_strafe := bool(cfg.get("strafe", false))
	var eng_n := 24 if int(cfg["engines"]) <= 1 else 15
	var eng_pitch := 0.78
	match kind:
		"fokker_cx": eng_pitch = 0.86
		"fokker_tv": eng_pitch = 0.94
		"blenheim": eng_pitch = 1.02
		"fokker_cv": eng_pitch = 0.82
		"fokker_dxxi": eng_pitch = 1.08
		"ju88": eng_pitch = 0.84
		"he111": eng_pitch = 0.74
	var cues: Array = [{"t": 0.1, "n": eng_n, "vol": 0.82, "pitch": eng_pitch}]
	if has_strafe:
		cues.append({"t": float(cfg["strafe_t"]), "n": 25, "vol": 0.86 if bombs > 0 else 0.92, "pitch": 1.04})
	if bombs > 0:
		var drop0 := float(cfg["drop"])
		var flight := float(cfg["flight"])
		var base_imp := drop0 + flight
		cues.append({"t": maxf(0.2, drop0 - 0.08), "n": 13, "vol": 0.72, "pitch": 1.06 if bombs == 1 else 1.0})
		var vol := 0.8
		var epitch := 1.08
		if kind == "fokker_tv":
			vol = 0.86
			epitch = 0.96
		elif bombs >= 5:
			vol = 0.52
			epitch = 0.92
		elif bombs > 1:
			vol = 0.64
		for b in bombs:
			var imp_t := base_imp + (0.16 * float(b) if bombs > 1 else 0.0)
			cues.append({"t": imp_t, "n": 14, "vol": vol, "pitch": epitch + 0.04 * float(b % 3)})
	return cues


func _fj_air_geom(kind: String, C: Vector2, tau: float, k: float) -> Dictionary:
	var cfg := _fj_cfg(kind)
	if cfg.is_empty():
		return {"pos": C, "rot": 0.0, "width": 180.0 * k, "alpha": 0.0, "active": false, "key": "", "mode": "plane"}
	var pass_t := float(cfg["pass"])
	var start_off: Vector2 = cfg["start"]
	var end_off: Vector2 = cfg["end"]
	var u := _cl(tau / pass_t)
	var pos := C + start_off.lerp(end_off, u) * k
	var heading := (end_off - start_off).angle()
	var alpha := _cl(minf(tau / 0.2, (pass_t - tau) / 0.25))
	return {"pos": pos, "rot": heading + PI * 0.5, "width": float(cfg["width"]) * k,
		"alpha": alpha, "active": tau >= 0.0 and tau < pass_t, "key": str(cfg["plane"]),
		"mode": "plane", "u": u, "heading": heading}


## 按 board 上标记的实际排版算目标贴图槽位（单位以格半径 r 计）。
## 返回 Vector3(dx, dy, width)，z <= 0 表示没找到。
func _marker_slot(entries: Array, hx: String, image_path: String, is_air: bool) -> Vector3:
	var r: float = _r()
	if r <= 0.01:
		return Vector3.ZERO
	var texs: Array = []
	var idx := -1
	for e in entries:
		if str(e.get("hex", "")) != hx:
			continue
		var tex = e.get("texture", null)
		if tex == null:
			continue
		var tp := ""
		if tex is Texture2D:
			tp = (tex as Texture2D).resource_path
		if idx < 0 and image_path != "" and tp == image_path:
			idx = texs.size()
		texs.append(tex)
	if texs.is_empty():
		return Vector3.ZERO
	if idx < 0:
		idx = 0
	var n := mini(texs.size(), 4)
	var iw := r * (0.92 if is_air else 0.95)
	if n >= 2:
		iw = r * (0.78 if is_air else 0.78)
	if n >= 3:
		iw = r * (0.68 if is_air else 0.66)
	if n >= 4:
		iw = r * (0.60 if is_air else 0.56)
	iw = maxf(15.0 if is_air else 16.0, iw)
	var gap := iw * (0.52 if is_air else 0.68)
	var dx := -gap * float(n - 1) * 0.5 + gap * float(idx)
	var dy := r * 0.42 if is_air else -r * 0.06
	return Vector3(dx / r, dy / r, iw / r)


func _add_scene(kind: String, extra: Dictionary) -> Dictionary:
	if board == null:
		return {}
	_seq += 1
	var s := {
		"id": _seq, "kind": kind, "t": 0.0, "dur": float(DUR.get(kind, 5.0)),
		"delay": float(extra.get("delay", 0.0)), "cued": {}, "loops": [],
		"seed": 100 + _seq * 13,
	}
	s.merge(extra, true)
	if kind == "para":
		s["drops"] = [_make_para_drop(str(s.get("hx", "")), int(s["seed"]))]
		var land_t := 2.82 + _rng.randf() * 0.28
		s["drops"][0]["landAt"] = land_t
		# 伞兵落地后的算子弹出/冲击环持续 0.55s，盘面真算子等弹出结束再显示。
		s["hide_until"] = land_t + 0.55
	if _scenes.size() >= MAX_SCENES:
		var old: Dictionary = _scenes.pop_front()
		_cleanup_scene(old)
	_scenes.append(s)
	_ensure_process()
	queue_redraw()
	if board != null:
		board.queue_redraw()
	return s


func _cleanup_scene(s: Dictionary) -> void:
	for key in s.get("loops", []):
		audio.stop_loop(str(key))


func _ensure_process() -> void:
	set_process(not _scenes.is_empty() or not _march.is_empty())


func is_hex_hidden(hx: String) -> bool:
	for s in _scenes:
		if str(s.get("hide_hx", "")) == hx and float(s.get("t", 0.0)) < float(s.get("hide_until", 0.0)):
			return true
	return false


## 挺进动画期间，目标格上的该算子由动画层接管，直到滑入落位再显示真算子。
func is_unit_hidden(uid: String, hx: String) -> bool:
	for s in _scenes:
		if str(s.get("kind", "")) == "advance" and str(s.get("uid", "")) == uid \
				and str(s.get("hx", "")) == hx and float(s.get("t", 0.0)) < float(s.get("hide_until", 0.0)):
			return true
	return false


## 伞降防空动画自己画下落中的伞兵时，暂时收起盘面的跳伞小人占位标记。
func is_para_marker_hidden(hx: String) -> bool:
	for s in _scenes:
		if bool(s.get("self_para", false)) and str(s.get("hx", "")) == hx:
			return true
	return false


func _process(delta: float) -> void:
	var i := _scenes.size() - 1
	while i >= 0:
		var s: Dictionary = _scenes[i]
		if float(s["delay"]) > 0.0:
			s["delay"] = float(s["delay"]) - delta
			i -= 1
			continue
		s["t"] = float(s["t"]) + delta
		_run_cues(s)
		if float(s["t"]) >= float(s["dur"]):
			_cleanup_scene(s)
			_scenes.remove_at(i)
		i -= 1
	if not _march.is_empty():
		_march_t += delta
	if not _march_audio.is_empty():
		_march_audio_t += delta
		_run_march_cues()
		if _march_audio_t >= float(_march_audio.get("dur", 0.45)):
			_stop_march_audio(0.16 if str(_march_audio.get("cat", "")) == "inf" else 0.0)
	var active: bool = not _scenes.is_empty() or not _march.is_empty() or not _march_audio.is_empty()
	set_process(active)
	queue_redraw()
	if board != null:
		board.queue_redraw()


func _run_cues(s: Dictionary) -> void:
	if float(s["delay"]) > 0.0:
		return
	var cues: Array = _cues_for(str(s["kind"]), s)
	var t := float(s["t"])
	for idx in cues.size():
		if s["cued"].has(idx):
			continue
		var c: Dictionary = cues[idx]
		var at := float(c.get("t", 0.0))
		if t >= at:
			s["cued"][idx] = true
			if bool(c.get("loop", false)):
				var key := "%d:%d" % [int(s["id"]), idx]
				audio.start_loop(key, int(c["n"]), float(c.get("vol", 1.0)), float(c.get("mix", 1.0)))
				s["loops"].append(key)
				var stop_at := float(c.get("stop", float(s["dur"]) - 0.1))
				s["cued"]["stop_%d" % idx] = stop_at
				s["cued"]["key_%d" % idx] = key
			else:
				audio.play(int(c["n"]), float(c.get("vol", 1.0)), float(c.get("pitch", 1.0)), float(c.get("mix", 1.0)))
		if s["cued"].has("stop_%d" % idx) and t >= float(s["cued"]["stop_%d" % idx]):
			var key2 := str(s["cued"]["key_%d" % idx])
			if s["cued"].has("stopped_%d" % idx):
				continue
			s["cued"]["stopped_%d" % idx] = true
			audio.stop_loop(key2)


func _run_march_cues() -> void:
	if _march_audio.is_empty():
		return
	var cat: String = _march_audio.get("cat", "inf")
	var cued: Dictionary = _march_audio.get("cued", {})
	var t: float = _march_audio_t
	if cat == "ship":
		if not cued.has("horn1") and t >= 0.10:
			cued["horn1"] = true
			audio.play(33, 0.95, 1.0, 1.25)
		if not cued.has("horn2") and t >= 2.15:
			cued["horn2"] = true
			audio.play(33, 0.85, 0.97, 1.1)
	_march_audio["cued"] = cued


func _cues_for(kind: String, s: Dictionary) -> Array:
	match kind:
		"para": return [{"t": 0.0, "n": 1, "vol": 0.9}]
		"glider": return [{"t": 0.0, "n": 2, "vol": 0.95}]
		"fire": return [{"t": 0.14, "n": 7, "vol": 0.95}]
		"arty": return [{"t": 0.0, "n": 8, "vol": 0.95}, {"t": 0.46, "n": 9, "vol": 0.7}, {"t": 1.56, "n": 10, "vol": 0.95}]
		"advance":
			# 挺进音效按兵种区分：步兵军靴小跑；坦克装甲引擎轰鸣一次成型的推进声。
			var acat := str(s.get("cat", "inf"))
			if acat == "tank":
				return [{"t": 0.0, "n": 36, "vol": 0.95}]
			if acat == "inf" or acat == "bike":
				return [{"t": 0.0, "n": 35, "vol": 1.0, "loop": true, "stop": 0.66}]
			return []
		"offmap_arty":
			var olane := _offmap_lane_info(s)
			var ostag := float(olane.x) * 0.09
			var ocount := float(olane.y)
			return [{"t": 0.05 + ostag, "n": 8, "vol": 0.86 / sqrt(ocount)}, {"t": 0.26 + ostag, "n": 8, "vol": 0.92 / sqrt(ocount), "pitch": 1.04},
				{"t": 0.47 + ostag, "n": 8, "vol": 0.88 / sqrt(ocount), "pitch": 0.96}, {"t": 0.42 + ostag, "n": 9, "vol": 0.62},
				{"t": 1.60, "n": 10, "vol": 0.9 / sqrt(ocount)}, {"t": 1.81, "n": 10, "vol": 0.84 / sqrt(ocount)}, {"t": 2.02, "n": 10, "vol": 0.88 / sqrt(ocount)}]
		"stuka": return [{"t": 0.0, "n": 11, "vol": 0.9}, {"t": 1.22, "n": 12, "vol": 0.9},
			{"t": 1.45, "n": 12, "vol": 0.5, "pitch": 1.06}, {"t": 1.92, "n": 12, "vol": 0.52, "pitch": 0.96},
			{"t": 2.48, "n": 13, "vol": 0.82}, {"t": 4.2, "n": 14, "vol": 0.98}]
		"ju52land": return [{"t": 0.0, "n": 23, "vol": 0.95}]
		"seaplane": return [{"t": 0.0, "n": 37, "vol": 0.95}]
		"rocket": return [{"t": 0.12, "n": 16, "vol": 0.95}, {"t": 0.55, "n": 17, "vol": 0.78},
			{"t": 1.82, "n": 18, "vol": 0.9}, {"t": 2.2, "n": 18, "vol": 0.72}, {"t": 2.52, "n": 18, "vol": 0.82}, {"t": 2.84, "n": 18, "vol": 0.7}]
		"heavy": return [{"t": 0.12, "n": 19, "vol": 0.8}, {"t": 1.17, "n": 19, "vol": 0.7}, {"t": 0.45, "n": 20, "vol": 0.55}, {"t": 1.5, "n": 20, "vol": 0.52},
			{"t": 1.75, "n": 21, "vol": 0.7}, {"t": 1.96, "n": 21, "vol": 0.64}, {"t": 2.05, "n": 21, "vol": 0.68},
			{"t": 2.82, "n": 21, "vol": 0.62}, {"t": 3.05, "n": 21, "vol": 0.66}, {"t": 3.14, "n": 21, "vol": 0.6}]
		"insair":
			var iplane := str(s.get("plane", ""))
			if iplane == "p47":
				return [{"t": 0.10, "n": 27, "vol": 0.9}, {"t": 1.25, "n": 13, "vol": 0.72}, {"t": 2.54, "n": 14, "vol": 0.9}]
			if iplane == "bf109":
				return [{"t": 0.10, "n": 24, "vol": 0.9}, {"t": 1.20, "n": 13, "vol": 0.72}, {"t": 2.36, "n": 14, "vol": 0.9}]
			return [{"t": 0.18, "n": 26, "vol": 0.92}, {"t": 1.33, "n": 17, "vol": 0.72},
				{"t": 2.07, "n": 18, "vol": 0.86}, {"t": 2.13, "n": 18, "vol": 0.72}, {"t": 2.18, "n": 18, "vol": 0.8}, {"t": 2.24, "n": 18, "vol": 0.72}]
		"rosair":
			var rplane := "il2" if str(s.get("plane", "")) == "il2" else "bf109"
			return [{"t": 0.12, "n": 25 if rplane == "il2" else 24, "vol": 0.92}, {"t": 1.03, "n": 12, "vol": 0.5, "pitch": 1.06},
				{"t": 1.22, "n": 13, "vol": 0.74}, {"t": 2.50, "n": 14, "vol": 0.94}]
		"afbair":
			var aplane := "bf109" if str(s.get("plane", "")) == "bf109" else "il2"
			var acues: Array = [{"t": 0.10, "n": 24 if aplane == "bf109" else 25, "vol": 0.9},
				{"t": 0.93, "n": 12, "vol": 0.62, "pitch": 1.08}]
			if not bool(s.get("breakdown", false)):
				acues.append({"t": 1.20, "n": 13, "vol": 0.72})
				acues.append({"t": 2.36, "n": 14, "vol": 0.92})
			return acues
		"he111", "ju88", "fokker_cv", "fokker_cx", "fokker_tv", "blenheim", "fokker_dxxi":
			return _fj_cues(str(s["kind"]))
		"aa1": return [{"t": 0.0, "n": 15, "vol": 0.26}, {"t": 0.45, "n": 28, "vol": 1.15}]
		"aa2": return [{"t": 0.0, "n": 15, "vol": 0.28}, {"t": 0.45, "n": 29, "vol": 1.0}]
		"aa3": return [{"t": 0.0, "n": 15, "vol": 0.28}, {"t": 0.55, "n": 30, "vol": 1.0}]
		"shipgun": return [{"t": 0.5, "n": 34, "vol": 0.95, "mix": 1.15}, {"t": 1.15, "n": 20, "vol": 0.55}, {"t": 1.7, "n": 20, "vol": 0.52},
			{"t": 2.25, "n": 21, "vol": 0.74}, {"t": 2.57, "n": 21, "vol": 0.68}, {"t": 2.89, "n": 21, "vol": 0.74}, {"t": 3.21, "n": 21, "vol": 0.68}]
		"shipaa": return [{"t": 0.0, "n": 15, "vol": 0.28}, {"t": 0.45, "n": 29, "vol": 0.95, "mix": 1.85}, {"t": 0.55, "n": 30, "vol": 0.95, "mix": 2.05}]
		"shatter": return [{"t": 0.0, "n": 10, "vol": 0.42, "pitch": 1.18, "mix": 0.8}]
	return []


# ---------------------------------------------------------------- 绘制入口
func _draw() -> void:
	if board == null:
		return
	for s in _scenes:
		if float(s.get("delay", 0.0)) > 0.0 or str(s.get("kind", "")) == "shatter":
			continue
		_draw_scene(s, float(s["t"]))
	for s in _scenes:
		if float(s.get("delay", 0.0)) > 0.0 or str(s.get("kind", "")) != "shatter":
			continue
		_draw_scene(s, float(s["t"]))
	if not _march.is_empty():
		_draw_march_ambient(_march_t)


func _draw_scene(s: Dictionary, t: float) -> void:
	match str(s["kind"]):
		"para": _draw_para(s, t)
		"glider": _draw_glider(s, t)
		"ju52land": _draw_ju52land(s, t)
		"seaplane": _draw_seaplane(s, t)
		"fire": _draw_fire(s, t)
		"arty": _draw_arty(s, t)
		"offmap_arty": _draw_offmap_arty(s, t)
		"stuka": _draw_stuka(s, t)
		"rocket": _draw_rocket(s, t)
		"heavy": _draw_heavy(s, t)
		"insair", "rosair", "afbair": _draw_air_strike(s, t)
		"fokker_cv", "fokker_cx", "fokker_dxxi": _draw_fj_strafe(s, t, str(s["kind"]))
		"fokker_tv", "blenheim", "ju88", "he111": _draw_fj_bomber(s, t, str(s["kind"]))
		"aa1", "aa2", "aa3", "shipaa": _draw_aa(s, t, int(s.get("tier", 1)))
		"shipgun": _draw_shipgun(s, t)
		"shatter": _draw_shatter(s, t)
		"arrive": _draw_arrive(s, t)
		"advance": _draw_advance(s, t)


# ---------------------------------------------------------------- 基础基元
func _cl(v: float, a: float = 0.0, b: float = 1.0) -> float:
	return clampf(v, a, b)


func _ease_out(t: float) -> float:
	var u := _cl(t)
	return 1.0 - pow(1.0 - u, 3.0)


func _ease_in_out(t: float) -> float:
	var u := _cl(t)
	return 2.0 * u * u if u < 0.5 else 1.0 - pow(-2.0 * u + 2.0, 2.0) / 2.0


func _bez3(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, u: float) -> Vector2:
	var v := 1.0 - u
	return p0 * (v * v * v) + p1 * (3.0 * v * v * u) + p2 * (3.0 * v * u * u) + p3 * (u * u * u)


func _bez3d(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, u: float) -> Vector2:
	var v := 1.0 - u
	return (p1 - p0) * (3.0 * v * v) + (p2 - p1) * (6.0 * v * u) + (p3 - p2) * (3.0 * u * u)


func _bez2(p0: Vector2, p1: Vector2, p2: Vector2, u: float) -> Vector2:
	var v := 1.0 - u
	return p0 * (v * v) + p1 * (2.0 * v * u) + p2 * (u * u)


func _soft_shadow(pos: Vector2, rx: float, ry: float, a: float) -> void:
	if a <= 0.004 or rx <= 0.2:
		return
	var sx := 1.0
	var sy := maxf(0.08, ry / maxf(0.01, rx))
	draw_set_transform(pos, 0.0, Vector2(sx, sy))
	draw_circle(Vector2.ZERO, rx, Color(0.03, 0.035, 0.02, a * 0.55))
	draw_circle(Vector2.ZERO, rx * 0.72, Color(0.03, 0.035, 0.02, a * 0.5))
	draw_circle(Vector2.ZERO, rx * 0.44, Color(0.03, 0.035, 0.02, a * 0.45))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _smoke(pos: Vector2, r: float, alpha: float, col: Color = Color(0.76, 0.72, 0.61)) -> void:
	if alpha <= 0.004 or r <= 0.25:
		return
	draw_circle(pos, r, Color(col.r * 0.78, col.g * 0.78, col.b * 0.78, alpha * 0.35))
	draw_circle(pos - Vector2(r * 0.12, r * 0.14), r * 0.76, Color(col.r, col.g, col.b, alpha * 0.5))
	draw_circle(pos - Vector2(r * 0.24, r * 0.28), r * 0.46, Color(minf(1.0, col.r * 1.13), minf(1.0, col.g * 1.1), minf(1.0, col.b * 1.05), alpha * 0.72))


func _glow(pos: Vector2, radius: float, col: Color, alpha: float) -> void:
	if alpha <= 0.004 or radius <= 0.3:
		return
	draw_circle(pos, radius, Color(col.r, col.g, col.b, alpha * 0.16))
	draw_circle(pos, radius * 0.64, Color(minf(1.0, col.r + 0.1), minf(1.0, col.g + 0.08), minf(1.0, col.b + 0.05), alpha * 0.36))
	draw_circle(pos, radius * 0.36, Color(1.0, 0.96, 0.82, alpha * 0.75))


func _hex_mark(pos: Vector2, t: float, col: Color, R: float, fill_col: Color = Color(1.0, 0.48, 0.22), fill_a: float = 0.11, width: float = 3.0) -> void:
	var pulse := 0.62 + 0.38 * sin(t * 5.2)
	var poly := HexGrid.hex_corners(pos, R)
	draw_colored_polygon(poly, Color(fill_col.r, fill_col.g, fill_col.b, fill_a))
	var line := HexGrid.hex_polyline(pos, R + 1.0)
	draw_polyline(line, Color(col.r, col.g, col.b, col.a * (0.65 + 0.3 * pulse)), width, true)


func _dust(pos: Vector2, age: float, seed: int, scale: float = 1.0, dur: float = 0.95, count: int = 12, alpha_mul: float = 1.0) -> void:
	if age < 0.0 or age > dur:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = seed + 77
	for i in count:
		var ang := rng.randf() * TAU
		var dist := 14.0 + rng.randf() * 26.0
		var r0 := 9.0 + rng.randf() * 10.0
		var ph := rng.randf() * 6.0
		var lift := 10.0 + rng.randf() * 24.0
		var delay := rng.randf() * 0.12
		var a := age - delay
		if a <= 0.0:
			continue
		var uu := _cl(a / dur)
		var rad := lerpf(14.0, 58.0 + dist * 1.15, _ease_out(uu)) * scale
		var p := pos + Vector2(cos(ang) * rad + sin(uu * 5.0 + ph) * 5.0, sin(ang) * rad * 0.46 - lift * uu * scale)
		var r := (r0 + 16.0 * uu) * scale
		var al := pow(1.0 - uu, 1.5) * 0.42 * alpha_mul * minf(1.0, a / 0.05)
		_smoke(p, r, al, Color(0.77, 0.72, 0.61))


func _scorch(pos: Vector2, age: float, s: float = 1.0) -> void:
	if age < 0.0 or age > 2.2:
		return
	var kk: float = _r() / 51.5
	s *= kk
	var a := minf(1.0, age / 0.18) * 0.58 * clampf(1.0 - (age - 0.85) / 1.35, 0.0, 1.0)
	if a < 0.02:
		return
	draw_set_transform(pos + Vector2(0, 8), 0.0, Vector2(1.0, 0.52))
	var R := 78.0 * s
	draw_circle(Vector2.ZERO, R, Color(0.04, 0.035, 0.03, a * 0.22))
	draw_circle(Vector2.ZERO, R * 0.74, Color(0.05, 0.04, 0.03, a * 0.36))
	draw_circle(Vector2.ZERO, R * 0.46, Color(0.06, 0.05, 0.035, a * 0.72))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _muzzle(pos: Vector2, ang: float, age: float, dur: float, scale: float = 1.0, seed: int = 1) -> void:
	if age < 0.0 or age > dur:
		return
	scale *= _r() / 51.5
	var u := age / dur
	var al := pow(1.0 - u, 1.5)
	var R := (30.0 + 22.0 * u) * scale
	_glow(pos, R, Color(1.0, 0.78, 0.34), al)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed * 13 + 5
	for i in 7:
		var a := (rng.randf() - 0.5) * 1.05
		var l := (18.0 + rng.randf() * 42.0) * scale * (1.0 - 0.35 * u)
		var dir := Vector2.from_angle(ang + a)
		draw_line(pos + dir * 4.0, pos + dir * l, Color(1.0, 0.92, 0.67, 0.9 * al), (5.4 if i == 0 else 2.6) * scale * (1.0 - u * 0.4), true)


func _tracer(from: Vector2, to: Vector2, p: float, width: float = 2.2, col: Color = Color(1.0, 0.8, 0.41), alpha: float = 1.0) -> void:
	if p <= 0.0 or alpha <= 0.01:
		return
	var u := minf(p, 1.0)
	var head := from.lerp(to, u)
	var tail := from.lerp(to, maxf(0.0, u - 0.22))
	draw_line(tail, head, Color(col.r, col.g, col.b, 0.28 * alpha), width * 2.8, true)
	draw_line(tail, head, Color(1.0, 0.957, 0.824, 0.95 * alpha), width, true)
	draw_circle(head, width * 0.72, Color(1.0, 0.965, 0.863, 0.95 * alpha))


func _shell(from: Vector2, to: Vector2, u: float, width: float, col: Color = Color(1.0, 0.75, 0.36)) -> void:
	if u < 0.0 or u > 1.0:
		return
	for k in range(1, 8):
		var uk := u - float(k) * 0.035
		if uk <= 0.0:
			break
		_smoke(from.lerp(to, uk), 2.2 + float(k) * 0.7, 0.16 * (1.0 - float(k) / 9.0), Color(0.89, 0.86, 0.8))
	var head := from.lerp(to, u)
	var tail := from.lerp(to, maxf(0.0, u - 0.075))
	draw_line(tail, head, Color(col.r, col.g, col.b, 0.42), width * 3.2, true)
	draw_line(tail, head, Color(1.0, 0.965, 0.84, 0.97), width * 1.15, true)
	_glow(head, width * 2.8, Color(1.0, 0.7, 0.25), 1.0)


func _explosion(pos: Vector2, age: float, s: float = 1.0, seed: int = 1) -> void:
	if age < 0.0 or age > 2.4:
		return
	s *= _r() / 51.5
	var rng := RandomNumberGenerator.new()
	# 1) 外围低尘
	if age < 1.0:
		var u := age / 1.0
		rng.seed = seed * 31 + 7
		for i in 16:
			var ang := rng.randf() * TAU
			var d := 18.0 + rng.randf() * 26.0
			var r0 := 14.0 + rng.randf() * 15.0
			var ph := rng.randf() * 6.0
			var rad := lerpf(22.0, 120.0, _ease_out(u)) * s * (0.75 + d / 140.0)
			var p := pos + Vector2(cos(ang) * rad + sin(u * 4.0 + ph) * 6.0, sin(ang) * rad * 0.5 - 12.0 * u * s)
			_smoke(p, (r0 + 22.0 * u) * s, pow(1.0 - u, 1.25) * 0.34 * minf(1.0, age / 0.06), Color(0.69, 0.64, 0.53))
	# 2) 中心火球
	if age < 0.62:
		var u := age / 0.62
		if age < 0.25:
			var uu := age / 0.25
			_glow(pos, (42.0 + 118.0 * uu) * s, Color(1.0, 0.72, 0.22), (1.0 - uu) * 0.96)
		rng.seed = seed * 131 + 9
		for i in 9:
			var ang := rng.randf() * TAU
			var dist := rng.randf() * 46.0 * s
			var base_r := (22.0 + rng.randf() * 28.0) * s
			var ph := rng.randf() * 6.0
			var lift := 20.0 + rng.randf() * 36.0
			var e := _ease_out(u)
			var p := pos + Vector2(cos(ang) * dist * (0.35 + 0.9 * e), sin(ang) * dist * 0.55 * (0.35 + 0.9 * e) - lift * e * s)
			var r := base_r * (0.72 + 0.95 * e)
			var al := pow(1.0 - u, 1.25) * (0.55 + 0.35 * rng.randf())
			_glow(p, r, Color(1.0, 0.6, 0.18), al)
	# 3) 冲击波环
	if age < 0.58:
		var u := age / 0.58
		var R := (26.0 + 152.0 * _ease_out(u)) * s
		draw_set_transform(pos + Vector2(0, 4), 0.0, Vector2(1.0, 0.56))
		draw_arc(Vector2.ZERO, R, 0.0, TAU, 40, Color(1.0, 0.93, 0.79, pow(1.0 - u, 1.8) * 0.82), (6.5 * (1.0 - u) + 1.1) * s, true)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# 4) 飞溅火星
	if age < 1.05:
		rng.seed = seed * 271 + 3
		for i in 34:
			var ang := rng.randf() * TAU
			var sp := (110.0 + rng.randf() * 250.0) * s
			var life := 0.32 + rng.randf() * 0.62
			var delay := rng.randf() * 0.10
			var sz := 1.2 + rng.randf() * 2.0
			var a := age - delay
			if a <= 0.0 or a >= life:
				continue
			var uu := a / life
			var p1 := pos + Vector2(cos(ang) * sp * a, sin(ang) * sp * 0.55 * a - 70.0 * s * a + 130.0 * s * a * a)
			var a0 := maxf(0.0, a - 0.045)
			var p0 := pos + Vector2(cos(ang) * sp * a0, sin(ang) * sp * 0.55 * a0 - 70.0 * s * a0 + 130.0 * s * a0 * a0)
			draw_line(p0, p1, Color(1.0, 0.65 + 0.27 * (1.0 - uu), 0.31, pow(1.0 - uu, 1.1) * 0.95), sz * (1.0 - uu * 0.5), true)
	# 5) 烟柱
	if age > 0.03:
		rng.seed = seed * 613 + 17
		var puffs: Array = []
		for i in 22:
			var delay := 0.04 + rng.randf() * (0.30 + 0.12 * s)
			var life := 0.70 + rng.randf() * (0.85 + 0.20 * s)
			var bx := (rng.randf() - 0.5) * 76.0 * s
			var by := (rng.randf() - 0.5) * 30.0 * s
			var r0 := (13.0 + rng.randf() * 22.0) * s
			var rise := (36.0 + rng.randf() * 88.0) * s
			var ph := rng.randf() * 6.0
			var drift := (rng.randf() - 0.35) * 34.0 * s
			var dark := rng.randf()
			puffs.append({"delay": delay, "life": life, "bx": bx, "by": by, "r0": r0,
				"rise": rise, "ph": ph, "drift": drift, "dark": dark})
		puffs.sort_custom(func(a, b): return float(a["delay"]) < float(b["delay"]))
		for p in puffs:
			var a := age - float(p["delay"])
			if a <= 0.0 or a >= float(p["life"]):
				continue
			var uu := a / float(p["life"])
			var e := _ease_out(uu)
			var px := pos.x + float(p["bx"]) * (0.5 + 0.8 * e) + float(p["drift"]) * pow(uu, 1.2) + sin(uu * 5.2 + float(p["ph"])) * (5.0 + 7.0 * uu) * s
			var py := pos.y + float(p["by"]) * (0.5 + 0.5 * e) - float(p["rise"]) * pow(uu, 0.72)
			var r := float(p["r0"]) * (0.55 + 1.35 * pow(uu, 0.62))
			var al := 0.66 * pow(sin(PI * minf(1.0, uu * 1.08)), 0.72) * minf(1.0, a / 0.07)
			var shade := (48.0 + 34.0 * uu + 18.0 * float(p["dark"])) / 255.0
			_smoke(Vector2(px, py), r, al, Color(shade + 0.04, shade + 0.01, maxf(0.02, shade - 0.02)))


func _aircraft(key: String, pos: Vector2, rot: float, width: float, alpha: float = 1.0, shadow: bool = true, roll: float = 0.0, sx: float = 1.0) -> void:
	var tex := _air_tex(key)
	if tex == null or alpha <= 0.01:
		return
	var w := width
	var h := width * float(tex.get_height()) / float(maxi(1, tex.get_width()))
	if shadow:
		draw_set_transform(pos + Vector2(22.0 * _k(), 28.0 * _k()), rot, Vector2(sx, 1.0))
		draw_texture_rect(tex, Rect2(-w * 0.5, -h * 0.5, w, h), false, Color(0.0, 0.0, 0.0, 0.24 * alpha))
	draw_set_transform(pos, rot, Vector2(maxf(0.15, 1.0 - absf(roll) * 0.55) * sx, 1.0))
	draw_texture_rect(tex, Rect2(-w * 0.5, -h * 0.5, w, h), false, Color(1, 1, 1, alpha))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _bomb(pos: Vector2, ang: float, sc: float) -> void:
	draw_set_transform(pos, ang, Vector2(sc, sc))
	draw_circle(Vector2(5, 7), 14.0, Color(0, 0, 0, 0.28))
	draw_rect(Rect2(-4.5, -14.0, 9.0, 27.0), Color(0.23, 0.24, 0.21), true)
	draw_rect(Rect2(-2.2, -11.0, 2.4, 18.0), Color(0.45, 0.46, 0.4), true)
	draw_colored_polygon(PackedVector2Array([Vector2(-4.5, 9), Vector2(-10.5, 18), Vector2(-4.5, 15)]), Color(0.17, 0.18, 0.16))
	draw_colored_polygon(PackedVector2Array([Vector2(4.5, 9), Vector2(10.5, 18), Vector2(4.5, 15)]), Color(0.17, 0.18, 0.16))
	draw_circle(Vector2(0, -14), 2.4, Color(0.84, 0.78, 0.56))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _counter(uid: String, pos: Vector2, width: float, rot: float = 0.0, alpha: float = 1.0, sx: float = 1.0, tint: Color = Color(1, 1, 1, 1)) -> void:
	var tex := _unit_tex(uid)
	if tex == null or alpha <= 0.01:
		return
	draw_set_transform(pos, rot, Vector2(sx, 1.0))
	draw_texture_rect(tex, Rect2(-width * 0.5, -width * 0.5, width, width), false, Color(tint.r, tint.g, tint.b, alpha))
	if tint.b > 0.0 and tint.g > 0.8 and tint.r < 0.5:
		pass
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _flash_rect(pos: Vector2, width: float, alpha: float, rot: float = 0.0) -> void:
	if alpha <= 0.02:
		return
	draw_set_transform(pos, rot, Vector2.ONE)
	draw_rect(Rect2(-width * 0.5, -width * 0.5, width, width), Color(1.0, 0.82, 0.48, alpha * 0.5), true)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _ring_at(pos: Vector2, radius: float, col: Color, width: float, sy: float = 0.5) -> void:
	draw_set_transform(pos, 0.0, Vector2(1.0, sy))
	draw_arc(Vector2.ZERO, radius, 0.0, TAU, 36, col, width, true)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


# ---------------------------------------------------------------- 场景 01 伞兵随机飘落
func _make_para_drop(hx: String, seed: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var sign_x := -1.0 if rng.randf() < 0.38 else 1.0
	return {
		"hx": hx,
		"entry_x": sign_x * rng.randf_range(0.20, 0.55),
		"entry_h": rng.randf_range(0.92, 1.18),
		"amp1": rng.randf_range(0.42, 0.72),
		"f1": rng.randf_range(0.55, 0.86),
		"ph1": rng.randf_range(0.0, TAU),
		"amp2": rng.randf_range(0.16, 0.34),
		"f2": rng.randf_range(1.15, 1.75),
		"ph2": rng.randf_range(0.0, TAU),
		"amp3": rng.randf_range(0.05, 0.13),
		"f3": rng.randf_range(2.4, 3.6),
		"ph3": rng.randf_range(0.0, TAU),
		"gust": rng.randf_range(-0.20, 0.26),
		"gust_at": rng.randf_range(0.42, 0.7),
		"tilt": rng.randf_range(0.10, 0.22),
		"flip_f": rng.randf_range(1.1, 2.2),
		"flip_ph": rng.randf_range(0.0, TAU),
		"bob": rng.randf_range(0.02, 0.055),
		"land_rot": rng.randf_range(-0.24, 0.24),
		"delay": 0.0,
		"landAt": 3.0,
	}


func _para_state(d: Dictionary, t: float, C: Vector2, r: float) -> Dictionary:
	var land_at := maxf(0.6, float(d["landAt"]))
	var u := _cl(t / land_at)
	var e := _ease_out(u)
	var gust_u := _cl((u - float(d["gust_at"])) / 0.28)
	var gust := float(d["gust"]) * sin(gust_u * PI) if u > float(d["gust_at"]) else 0.0
	var sway_u := u * PI * 3.0
	var main := sin(sway_u * float(d["f1"]) + float(d["ph1"])) * float(d["amp1"]) * (1.0 - 0.42 * u)
	var sec := sin(sway_u * float(d["f2"]) + float(d["ph2"])) * float(d["amp2"]) * (1.0 - 0.30 * u)
	var ter := sin(sway_u * float(d["f3"]) + float(d["ph3"])) * float(d["amp3"])
	var sway := (main + sec + ter + gust * sin(sway_u * 1.8)) * r
	var x := C.x + float(d["entry_x"]) * r * (1.0 - e) + sway
	var height := pow(1.0 - u, 1.42) * (1.0 + float(d["entry_h"])) * 1.35
	var bob := sin(sway_u * 1.6 + float(d["ph1"])) * float(d["bob"]) * r * (1.0 - 0.3 * u)
	var y := C.y - height * r + bob
	var rot := float(d["land_rot"]) * e + sin(sway_u * float(d["f1"]) * 0.9 + float(d["ph1"]) + 0.6) * float(d["tilt"]) * (1.0 - 0.65 * u)
	var flip := cos(t * float(d["flip_f"]) * 2.2 + float(d["flip_ph"]))
	var sx := flip
	if absf(sx) < 0.16:
		sx = 0.16 * signf(sx) if sx != 0.0 else 0.16
	return {"pos": Vector2(x, y), "rot": rot, "sx": sx, "u": u, "sway": sway, "landed": t >= land_at}


func _draw_para(s: Dictionary, t: float) -> void:
	var hx := str(s.get("hx", ""))
	if not board.state.hexes.has(hx):
		return
	var C := _hc(hx)
	var r: float = _r()
	var w := maxf(14.0, r * 1.35)
	var uid := str(s.get("uid", ""))
	var tex := _unit_tex(uid)
	for d in s.get("drops", []):
		var land_at := float(d["landAt"])
		if t >= land_at:
			var age := t - land_at
			var pop := _ease_out(minf(1.0, age / 0.34))
			var sc := lerpf(1.16, 1.0, pop)
			if age < 0.42:
				_ring_at(C + Vector2(0, r * 0.22), r * (0.42 + 1.12 * _ease_out(age / 0.72)), Color(0.78, 0.92, 0.55, (1.0 - age / 0.72) * 0.8), 3.2)
				_dust(C + Vector2(0, r * 0.18), age, int(s["seed"]) + 3, r / 51.5 * 0.8, 0.85, 10, 0.8)
			if tex != null and age < 0.55:
				_counter(uid, C, w * sc, float(d["land_rot"]) * (1.0 - pop), 1.0)
			if age < 0.6:
				_ring_at(C, w * (0.54 + 0.55 * pop), Color(1.0, 0.84, 0.47, (1.0 - pop) * 0.8), 2.4)
			continue
		var st := _para_state(d, t, C, r)
		var p: Vector2 = st["pos"]
		# 地面投影随高度收缩
		var h_ratio := _cl((C.y - p.y) / (r * 2.3), 0.0, 1.0)
		_soft_shadow(C + Vector2((p.x - C.x) * 0.42, r * 0.18), w * 0.42 * (0.62 + 0.38 * (1.0 - h_ratio)), w * 0.16, 0.10 + 0.22 * (1.0 - h_ratio))
		# 伞布与伞绳：伞衣完整悬在算子正上方，伞绳收束到算子顶边上方，不压在算子上。
		if tex != null:
			var rot := float(st["rot"])
			var canopy_w := w * 1.02
			var canopy_h := w * 0.28
			var cc := p + Vector2(0.0, -w * 0.98)
			var harness := p + Vector2(0.0, -w * 0.58).rotated(rot)
			var cord_col := Color(0.22, 0.21, 0.17, 0.68)
			for ci in [-0.40, -0.20, 0.20, 0.40]:
				var under := cc + Vector2(float(ci) * canopy_w, 0.0)
				draw_line(under, harness, cord_col, maxf(1.0, w * 0.020), true)
			var pts := PackedVector2Array()
			for i in 13:
				var a := PI + PI * float(i) / 12.0
				pts.append(cc + Vector2(cos(a) * canopy_w * 0.5, sin(a) * canopy_h * 0.92))
			draw_colored_polygon(pts, Color(0.80, 0.75, 0.57, 0.97))
			var apex := cc + Vector2(0.0, -canopy_h * 0.80)
			var skirt_x := [-0.5, -0.34, -0.17, 0.0, 0.17, 0.34, 0.5]
			for pi in skirt_x.size() - 1:
				if pi % 2 == 1:
					continue
				var pa := cc + Vector2(float(skirt_x[pi]) * canopy_w, 0.0)
				var pb := cc + Vector2(float(skirt_x[pi + 1]) * canopy_w, 0.0)
				draw_colored_polygon(PackedVector2Array([apex, pa, pb]), Color(0.55, 0.50, 0.36, 0.22))
			var rim := PackedVector2Array()
			for i in 13:
				var a3 := PI + PI * float(i) / 12.0
				rim.append(cc + Vector2(cos(a3) * canopy_w * 0.5, sin(a3) * canopy_h * 0.92))
			draw_polyline(rim, Color(0.49, 0.45, 0.33, 0.9), maxf(1.0, w * 0.028), true)
			draw_line(cc + Vector2(-canopy_w * 0.5, 0.0), cc + Vector2(canopy_w * 0.5, 0.0), Color(0.49, 0.45, 0.33, 0.85), maxf(1.0, w * 0.024), true)
			# 伞衣分瓣缝线（从伞顶向裙边放射，全部收在伞衣内）
			var seam_col := Color(0.60, 0.55, 0.40, 0.72)
			for ci2 in [-0.34, -0.17, 0.0, 0.17, 0.34]:
				var skirt := cc + Vector2(float(ci2) * canopy_w, 0.0)
				draw_line(apex, skirt, seam_col, maxf(1.0, w * 0.026), true)
			_counter(uid, p, w, rot, 1.0, clampf(float(st["sx"]), -1.0, 1.0))


# ---------------------------------------------------------------- 场景 02 滑翔机直接降落
func _draw_glider(s: Dictionary, t: float) -> void:
	var hx := str(s.get("hx", ""))
	if not board.state.hexes.has(hx):
		return
	var C := _hc(hx)
	var r: float = _r()
	var k := r / 51.5
	var w := maxf(18.0, r * 1.35)
	var uid := str(s.get("uid", ""))
	var touch := 1.58
	var stop := 2.72
	var p0 := C + Vector2(-390, -235) * k
	var p1 := C + Vector2(-250, -175) * k
	var p2 := C + Vector2(-120, -85) * k
	var p3 := C + Vector2(-30, -20) * k
	var endp := C + Vector2(42, 28) * k
	# 落位格高亮
	if t < 3.1:
		_hex_mark(C, t, Color(0.78, 0.92, 0.62), r * 0.96, Color(0.55, 0.8, 0.45), 0.09, 2.6)
	var state := {"pos": p0, "rot": 0.6, "scale": 0.82, "phase": "air", "u": 0.0}
	# 滑跑结束后的淡出阶段必须停在落点 endp；若沿用默认初值会把残影画回起始点 p0。
	if t < touch:
		var u := _cl(t / touch)
		var p := _bez3(p0, p1, p2, p3, u)
		var d := _bez3d(p0, p1, p2, p3, u)
		state = {"pos": p, "rot": d.angle() + PI * 0.5, "scale": lerpf(0.78, 0.95, _ease_in_out(u)), "phase": "air", "u": u}
	elif t < stop:
		var kk := _ease_out((t - touch) / (stop - touch))
		var dT := _bez3d(p0, p1, p2, p3, 1.0)
		var end_rot := (endp - p3).angle() + PI * 0.5
		state = {"pos": p3.lerp(endp, kk), "rot": lerpf(dT.angle() + PI * 0.5, end_rot, kk), "scale": 0.95, "phase": "roll", "k": kk}
	else:
		var end_rot2 := (endp - p3).angle() + PI * 0.5
		state = {"pos": endp, "rot": end_rot2, "scale": 0.95, "phase": "roll", "k": 1.0}
	# 接地擦痕 + 滑跑尘
	if t >= touch:
		var stp: Vector2 = state["pos"]
		var ang := (endp - p3).angle()
		var touched_len := stp.distance_to(p3)
		if touched_len > 4.0:
			for sg in [-1.0, 1.0]:
				var sgf: float = float(sg)
				var off := Vector2(-sin(ang), cos(ang)) * (19.0 * k) * sgf
				draw_line(p3 + off, stp + off, Color(0.16, 0.13, 0.09, 0.4 * minf(1.0, touched_len / (26.0 * k))), 4.6 * k, true)
		for i in 7:
			var at := touch + (stop - touch) * float(i) / 7.0
			var age := t - at
			if age < 0.0 or age > 0.95:
				continue
			var stk := _ease_out(float(i) / 7.0)
			var px := p3.lerp(endp, stk)
			var uu := age / 0.95
			_smoke(px + Vector2(sin(float(i) * 2.3 + 1.0) * 12.0 - 8.0, 20.0 - 18.0 * uu) * k, (18.0 + 28.0 * uu) * k, 0.30 * pow(1.0 - uu, 1.2), Color(0.77, 0.72, 0.6))
	# 机身
	if t < stop + 0.35:
		var pp: Vector2 = state["pos"]
		var air_u := float(state["u"]) if str(state["phase"]) == "air" else 1.0
		var persist := 1.0 if str(state["phase"]) == "air" else _cl(1.0 - (t - stop) / 0.35)
		var sc: float = float(state["scale"])
		var gray := 0.0
		_aircraft("dfs230", pp, float(state["rot"]) + sin(t * 1.8) * 0.03, 190.0 * k * sc, persist, true, 0.0)
		# 牵引绳残影（空中段）
		if str(state["phase"]) == "air" and air_u < 0.72:
			var tail := pp - Vector2.from_angle(float(state["rot"]) - PI * 0.5) * (190.0 * k * sc * 0.5)
			draw_line(tail, tail - Vector2(170.0 * k, 90.0 * k) * (1.0 - air_u), Color(0.5, 0.48, 0.4, 0.25 * (1.0 - air_u)), maxf(1.0, 1.6 * k), true)
	# 算子落位弹出
	var pop_at := stop - 0.34
	if t >= pop_at:
		var kk := _cl((t - pop_at) / 0.42)
		var pop := lerpf(0.66, 1.07, _ease_out(kk / 0.7)) if kk < 0.7 else lerpf(1.07, 1.0, _ease_out((kk - 0.7) / 0.3))
		_counter(uid, C, w * pop, 0.0, _cl(kk / 0.35))
		if kk < 1.0:
			_ring_at(C, w * (0.55 + 0.6 * _ease_out(kk)), Color(1.0, 0.84, 0.47, 0.75 * (1.0 - kk)), 2.4)
	# 落地瞬间轮胎烟
	var ta := t - touch
	if ta >= 0.0 and ta < 0.65:
		var kkk := ta / 0.65
		_smoke(p3 + Vector2(-10, 22) * k, (14.0 + 28.0 * kkk) * k, 0.36 * (1.0 - kkk), Color(0.81, 0.76, 0.66))
		_ring_at(p3 + Vector2(0, 16) * k, (22.0 + 70.0 * _ease_out(kkk)) * k, Color(0.91, 0.86, 0.72, 0.6 * pow(1.0 - kkk, 1.5)), 3.4 * (1.0 - kkk) + 1.0)


# ---------------------------------------------------------------- 场景 09 机降（Ju 52 着陆卸员）
func _draw_ju52land(s: Dictionary, t: float) -> void:
	var hx := str(s.get("hx", ""))
	if not board.state.hexes.has(hx):
		return
	var C := _hc(hx)
	var r: float = _r()
	var k := r / 51.5
	var w := maxf(18.0, r * 1.35)
	var uid := str(s.get("uid", ""))
	var touch := 2.55
	var stop := 4.05
	var p0 := C + Vector2(-775, -450) * k
	var p1 := C + Vector2(-430, -335) * k
	var p2 := C + Vector2(-170, -160) * k
	var p3 := C + Vector2(-35, -32) * k
	var endp := C + Vector2(60, 48) * k
	if t < 4.9:
		_hex_mark(C, t, Color(0.84, 0.93, 0.66), r * 0.98, Color(0.67, 0.84, 0.47), 0.09, 2.6)
	var pos := p0
	var rot := 0.6
	var sc := 0.68
	var phase := "air"
	var air_u := 0.0
	if t < touch:
		air_u = _cl(t / touch)
		pos = _bez3(p0, p1, p2, p3, air_u)
		var d := _bez3d(p0, p1, p2, p3, air_u)
		rot = d.angle() + PI * 0.5
		sc = lerpf(0.68, 1.0, air_u * air_u * (3.0 - 2.0 * air_u))
	else:
		var dT := _bez3d(p0, p1, p2, p3, 1.0)
		rot = dT.angle() + PI * 0.5
		var end_rot := (endp - p3).angle() + PI * 0.5
		var kk := _ease_out((t - touch) / (stop - touch))
		pos = p3.lerp(endp, kk)
		rot = lerpf(rot, end_rot, kk)
		sc = 1.0
		phase = "roll" if t < stop else "done"
		# 轮胎擦痕
		var ang := (endp - p3).angle()
		var touched_len := pos.distance_to(p3)
		if touched_len > 4.0:
			for sg in [-1.0, 1.0]:
				var sgf: float = float(sg)
				var off := Vector2(-sin(ang), cos(ang)) * (21.0 * k) * sgf
				draw_line(p3 + off, pos + off, Color(0.16, 0.13, 0.09, 0.44 * minf(1.0, touched_len / (28.0 * k))), 5.2 * k, true)
				draw_line(p3 + off, pos + off, Color(0.89, 0.83, 0.71, 0.26 * minf(1.0, touched_len / (28.0 * k))), 1.2 * k, true)
		for i in 7:
			var at := touch + (stop - touch) * float(i) / 7.0
			var age := t - at
			if age < 0.0 or age > 0.95:
				continue
			var stk := _ease_out(float(i) / 7.0)
			var px := p3.lerp(endp, stk)
			var uu := age / 0.95
			_smoke(px + Vector2(sin(float(i) * 2.3 + 1.0) * 12.0 - 8.0, 20.0 - 18.0 * uu) * k, (18.0 + 28.0 * uu) * k, 0.30 * pow(1.0 - uu, 1.2), Color(0.77, 0.72, 0.6))
			_smoke(px + Vector2(12, -16 - 12.0 * uu) * k, (14.0 + 22.0 * uu) * k, 0.18 * pow(1.0 - uu, 1.3), Color(0.78, 0.74, 0.63))
	if t < stop + 0.4:
		var persist := 1.0 if phase == "air" else _cl(1.0 - (t - stop) / 0.4)
		if phase == "air":
			_soft_shadow(pos + Vector2(34, 46) * sc * k, (36.0 + 34.0 * sc) * k, (17.0 + 13.0 * sc) * k, 0.04 + 0.25 * air_u)
		else:
			_soft_shadow(pos + Vector2(12, 20) * k, 62.0 * k, 25.0 * k, 0.30)
		_aircraft("ju52", pos, rot + sin(t * 1.7) * 0.025, 232.0 * k * sc, persist, false, 0.0)
		# 三发螺旋桨盘
		if persist > 0.05:
			for e in [Vector2(-36, -46), Vector2(36, -46), Vector2(0, -70)]:
				var rp: Vector2 = pos + e.rotated(rot) * k * sc
				_ring_at(rp, 19.0 * k * sc, Color(0.93, 0.95, 0.87, 0.16 * persist), 1.6 * k, 0.28)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# 触地瞬间轮胎烟与轻弹
	var ta := t - touch
	if ta >= 0.0 and ta < 0.65:
		var kk := _cl(ta / 0.65)
		_smoke(p3 + Vector2(-10, 22) * k, (14.0 + 28.0 * kk) * k, 0.36 * (1.0 - kk), Color(0.81, 0.76, 0.66))
		_smoke(p3 + Vector2(16, 8) * k, (12.0 + 24.0 * kk) * k, 0.30 * (1.0 - kk), Color(0.81, 0.76, 0.66))
		_ring_at(p3 + Vector2(0, 16) * k, (22.0 + 70.0 * _ease_out(kk)) * k, Color(0.91, 0.86, 0.72, 0.6 * pow(1.0 - kk, 1.5)), 3.4 * (1.0 - kk) + 1.0)
	# 卸下的算子弹出
	var pop1 := stop - 0.12
	if t >= pop1:
		var kk := _cl((t - pop1) / 0.42)
		var pop := lerpf(0.66, 1.07, _ease_out(kk / 0.7)) if kk < 0.7 else lerpf(1.07, 1.0, _ease_out((kk - 0.7) / 0.3))
		_counter(uid, C, w * pop, 0.0, _cl(kk / 0.35))
		if kk < 1.0:
			_ring_at(C, w * (0.55 + 0.6 * _ease_out(kk)), Color(1.0, 0.84, 0.47, 0.75 * (1.0 - kk)), 2.4)


# ---------------------------------------------------------------- FJ 2.4 水上飞机机降（He 59 水面着陆）
func _draw_seaplane(s: Dictionary, t: float) -> void:
	var hx := str(s.get("hx", ""))
	if not board.state.hexes.has(hx):
		return
	var C := _hc(hx)
	var r: float = _r()
	var k := r / 51.5
	var w := maxf(18.0, r * 1.35)
	var uid := str(s.get("uid", ""))
	var touch := 2.55
	var stop := 4.05
	var p0 := C + Vector2(-760, -440) * k
	var p1 := C + Vector2(-430, -310) * k
	var p2 := C + Vector2(-170, -140) * k
	var p3 := C + Vector2(-38, -26) * k
	var endp := C + Vector2(62, 46) * k
	# 落点格水面高亮
	if t < 4.9:
		_hex_mark(C, t, Color(0.72, 0.90, 0.98), r * 0.98, Color(0.48, 0.75, 0.90), 0.09, 2.6)
	var pos := p3
	var rot := 0.6
	var sc := 0.66
	var phase := "air"
	var air_u := 0.0
	if t < touch:
		air_u = _cl(t / touch)
		pos = _bez3(p0, p1, p2, p3, air_u)
		var d := _bez3d(p0, p1, p2, p3, air_u)
		rot = d.angle() + PI * 0.5
		sc = lerpf(0.66, 1.0, air_u * air_u * (3.0 - 2.0 * air_u))
		# 进场时水面上的飞机投影逐渐收紧
		_soft_shadow(pos + Vector2(34, 46) * sc * k, (36.0 + 34.0 * sc) * k, (17.0 + 13.0 * sc) * k, 0.04 + 0.25 * air_u)
	else:
		var dT := _bez3d(p0, p1, p2, p3, 1.0)
		var base_rot := dT.angle() + PI * 0.5
		var end_rot := (endp - p3).angle() + PI * 0.5
		var wt := minf(t, stop) - touch
		var wake_kk := _ease_out(_cl(wt / (stop - touch)))
		var bob := sin(wt * 5.2) * 2.4 * k * (1.0 - 0.55 * wake_kk)
		pos = p3.lerp(endp, wake_kk) + Vector2(0.0, bob)
		rot = lerpf(base_rot, end_rot, wake_kk) + sin(wt * 3.8) * 0.020
		sc = 1.0
		phase = "water" if t < stop else "done"
		var cur := p3.lerp(endp, wake_kk)
		var dirw := (endp - p3).normalized()
		var nrm := Vector2(-dirw.y, dirw.x)
		# 浮筒压在水面上的接触阴影
		_soft_shadow(cur + Vector2(10, 20) * k, 70.0 * k, 28.0 * k, 0.24)
		# 双浮筒滑水尾迹：两侧平行白沫 + 向后的 V 形扩散波纹
		var traveled := cur.distance_to(p3)
		if traveled > 3.0:
			var fade_w := 1.0 - _cl((t - stop) / 1.35)
			for sg in [-1.0, 1.0]:
				var sgf: float = float(sg)
				var off := nrm * (20.0 * k) * sgf
				draw_line(p3 + off, cur + off, Color(0.84, 0.94, 1.0, 0.42 * fade_w), maxf(1.5, 4.2 * k), true)
				draw_line(p3 - dirw * (6.0 * k) + off, p3 - dirw * (48.0 * k) + nrm * (56.0 * k) * sgf,
					Color(0.84, 0.94, 1.0, 0.28 * fade_w), maxf(1.0, 2.4 * k), true)
			for bi in 7:
				var pt := p3.lerp(cur, float(bi) / 6.0)
				if pt.distance_to(p3) > 4.0:
					draw_circle(pt + Vector2(sin(float(bi) * 2.2) * 12.0 * k, 0.0), (2.6 + float(bi % 2) * 1.2) * k,
						Color(0.90, 0.96, 1.0, 0.35 * fade_w))
	# 机身与水花
	if t < stop + 0.45:
		var persist := 1.0 if phase == "air" else _cl(1.0 - (t - stop) / 0.45)
		_aircraft("he59", pos, rot + sin(t * 1.7) * 0.025, 236.0 * k * sc, persist, false, 0.0)
		# 两台星形发动机的螺旋桨盘
		if persist > 0.05:
			for e in [Vector2(-52, -24), Vector2(52, -24)]:
				var rp: Vector2 = pos + e.rotated(rot) * k * sc
				_ring_at(rp, 17.0 * k * sc, Color(0.93, 0.95, 0.87, 0.16 * persist), 1.5 * k, 0.28)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# 触水瞬间：双浮筒水花、浪圈和沿滑水路径的水雾
	var ta := t - touch
	if ta >= 0.0:
		for ri in 3:
			var r_age := t - (touch + float(ri) * 0.22)
			if r_age >= 0.0 and r_age < 1.5:
				var ru := r_age / 1.5
				_ring_at(p3 + Vector2(0, 4) * k, (24.0 + 150.0 * _ease_out(ru)) * k,
					Color(0.82, 0.94, 1.0, 0.72 * pow(1.0 - ru, 1.4)), maxf(1.0, 3.6 * k * (1.0 - 0.7 * ru)), 0.42)
		for i in 14:
			var sgn := -1.0 if i % 2 == 0 else 1.0
			var age := t - (touch + 0.025 * float(i % 4))
			if age < 0.0 or age > 0.72:
				continue
			var uu := age / 0.72
			var spread := (24.0 + 68.0 * uu + float((i * 13) % 17) * 2.4) * k
			var px := p3.x + sgn * spread
			var py := p3.y + (float(i % 3) - 1.0) * 7.0 * k - sin(uu * PI) * (36.0 + float((i * 7) % 11) * 2.2) * k
			var rad := maxf(1.4, (5.2 * (1.0 - 0.55 * uu) + float(i % 3) * 1.3) * k)
			draw_circle(Vector2(px, py), rad, Color(0.88, 0.95, 1.0, 0.82 * (1.0 - uu)))
		for i in 9:
			var age2 := t - (touch + (stop - touch) * float(i) / 8.0)
			if age2 < 0.0 or age2 > 1.05:
				continue
			var uu2 := age2 / 1.05
			var px2 := p3.lerp(endp, _ease_out(float(i) / 8.0))
			var sgn2 := -1.0 if i % 2 == 0 else 1.0
			_smoke(px2 + Vector2(sgn2 * 20.0 * k - 14.0 * k + sin(float(i) * 2.1) * 8.0 * k, -8.0 * uu2 * k),
				(13.0 + 30.0 * uu2 + float(i % 3) * 4.0) * k, 0.30 * pow(1.0 - uu2, 1.3), Color(0.86, 0.93, 0.97))
		if ta < 0.8:
			var kk := ta / 0.8
			_smoke(p3 + Vector2(-20, 4) * k, (18.0 + 54.0 * kk) * k, 0.38 * (1.0 - kk), Color(0.86, 0.93, 0.97))
			_smoke(p3 + Vector2(20, -2) * k, (16.0 + 46.0 * kk) * k, 0.34 * (1.0 - kk), Color(0.86, 0.93, 0.97))
	# 卸下的算子弹出
	var pop1 := stop - 0.12
	if t >= pop1:
		var kk2 := _cl((t - pop1) / 0.42)
		var pop := lerpf(0.66, 1.07, _ease_out(kk2 / 0.7)) if kk2 < 0.7 else lerpf(1.07, 1.0, _ease_out((kk2 - 0.7) / 0.3))
		_counter(uid, C, w * pop, 0.0, _cl(kk2 / 0.35))
		if kk2 < 1.0:
			_ring_at(C, w * (0.55 + 0.6 * _ease_out(kk2)), Color(1.0, 0.84, 0.47, 0.75 * (1.0 - kk2)), 2.4)


# ---------------------------------------------------------------- 行军声景（尘土/尾流）
func _draw_march_ambient(t: float) -> void:
	if board == null or board.march_path.is_empty():
		return
	var pos: Vector2 = board._march_point()
	var prev: Vector2 = pos
	var i := int(floor(board._march_t)) - 1
	if i >= 0 and i < board.march_path.size() - 1:
		prev = board._hex_center(str(board.march_path[clampi(i, 0, board.march_path.size() - 1)]))
	var dir := pos - prev
	if dir.length() < 0.5:
		dir = Vector2.RIGHT
	dir = dir.normalized()
	var r: float = _r()
	var k := r / 51.5
	var cat: String = _march.get("cat", "inf")
	if cat == "ship":
		# 舰艏破浪 + 尾流 + 烟囱轻烟
		for j in 6:
			var back := pos - dir * (18.0 + float(j) * 22.0) * k
			var age := float(j) / 6.0
			var side := Vector2(-dir.y, dir.x)
			_smoke(back + side * (sin(t * 4.0 + j) * 8.0 * k), (14.0 + float(j) * 2.0) * k, (0.20 - age * 0.03), Color(0.9, 0.94, 0.95))
			_smoke(back - side * (14.0 + age * 10.0) * k, (9.0 + float(j) * 1.6) * k, 0.13, Color(0.92, 0.96, 0.98))
		var wake_pts := PackedVector2Array()
		for j in 9:
			var u := float(j) / 8.0
			var back2 := pos - dir * u * 120.0 * k
			var spread := 6.0 + u * 26.0
			var side2 := Vector2(-dir.y, dir.x)
			wake_pts.append(back2 + side2 * spread * k)
			draw_line(back2 - side2 * spread * k, back2 + side2 * spread * k, Color(0.92, 0.96, 0.98, 0.22 * (1.0 - u)), 2.0 * k, true)
		for j in 4:
			var sm := pos - dir * (14.0 + float(j) * 16.0) * k + Vector2(0, -16.0 - float(j) * 9.0) * k
			_smoke(sm, (8.0 + float(j) * 3.0) * k, 0.16 - float(j) * 0.03, Color(0.6, 0.6, 0.58))
	elif cat == "tank":
		var side3 := Vector2(-dir.y, dir.x)
		for sg in [-1.0, 1.0]:
			var sgf: float = float(sg)
			var bp := pos - dir * 14.0 * k + side3 * 15.0 * k * sgf
			_smoke(bp, (11.0 + 5.0 * sin(t * 9.0 + sgf)) * k, 0.20, Color(0.72, 0.67, 0.55))
		for j in 3:
			var bp2 := pos - dir * (30.0 + float(j) * 18.0) * k + Vector2(0, -6.0 * float(j)) * k
			_smoke(bp2, (10.0 + float(j) * 6.0) * k, 0.11 - float(j) * 0.025, Color(0.62, 0.6, 0.56))
	else:
		var back3 := pos - dir * 12.0 * k
		_smoke(back3 + Vector2(sin(t * 8.0) * 4.0, 5.0) * k, 9.0 * k, 0.15, Color(0.76, 0.71, 0.6))
		if cat == "bike":
			_smoke(back3 - dir * 12.0 * k, 7.0 * k, 0.10, Color(0.78, 0.73, 0.62))


# ---------------------------------------------------------------- 场景 04 步兵交火
func _draw_fire(s: Dictionary, t: float) -> void:
	var hx := str(s.get("hx", ""))
	if not board.state.hexes.has(hx):
		return
	var C := _hc(hx)
	var r: float = _r()
	var k := r / 51.5
	var origins: Array = []
	for fh in s.get("from_hexes", []):
		var fhs := str(fh)
		if board.state.hexes.has(fhs):
			origins.append(_hc(fhs))
	if origins.is_empty():
		var from_hx := str(s.get("from_hx", ""))
		if from_hx != "" and board.state.hexes.has(from_hx):
			origins.append(_hc(from_hx))
	if origins.is_empty():
		origins.append(C + Vector2(-210, 60) * k)
	var fixed: Array = []
	for o in origins:
		var op: Vector2 = o
		# 同一格内的攻击（例如突袭/碾压后同格交火）从格内一侧开火，而不是偏移到别处
		if op.distance_to(C) < r * 0.55:
			op = C + Vector2(-r * 0.62, r * 0.38)
		fixed.append(op)
	origins = fixed
	var life := float(DUR.get("fire", 2.35))
	var mark_fade := _cl((life - t) / 0.55)
	_hex_mark(C, t, Color(1.0, 0.52, 0.28, 0.66 * mark_fade), r * 0.98, Color(1.0, 0.5, 0.25), 0.07 * mark_fade, 2.2)
	var shots := [0.18, 0.33, 0.50, 0.67, 0.85]
	var rng := RandomNumberGenerator.new()
	rng.seed = int(s["seed"]) * 97 + 31
	var flash_t := 0.0
	for si in shots.size():
		var at: float = shots[si]
		var age := t - at
		if age < 0.0:
			continue
		if age < 0.28:
			flash_t = maxf(flash_t, exp(-age * 14.0))
		var A: Vector2 = origins[si % origins.size()]
		var ang := (C - A).angle()
		var mdot := 0.62 if A.distance_to(C) > r * 1.05 else 0.32
		var muzzle := A + Vector2.from_angle(ang + 0.16 + rng.randf_range(-0.12, 0.12)) * (r * mdot)
		if age < 0.16:
			_muzzle(muzzle, ang + rng.randf_range(-0.12, 0.12), age, 0.16, 0.45, int(s["seed"]) + si)
		# 每发枪口烟：各自缓慢上飘并在 0.6s 内渐隐，不在最后一发后整体硬切。
		if age < 0.62:
			var su := age / 0.62
			_smoke(muzzle + Vector2.from_angle(ang) * (8.0 + 26.0 * su) * k + Vector2(0.0, -15.0 * su) * k,
				(6.0 + 17.0 * su) * k, 0.26 * pow(1.0 - su, 1.45) * minf(1.0, age / 0.03), Color(0.76, 0.71, 0.6))
		for bi in 2:
			var target_pt := C + Vector2(rng.randf_range(-0.55, 0.55), rng.randf_range(-0.45, 0.45)) * r
			var travel := 0.15 + float(bi) * 0.05 + rng.randf_range(0.0, 0.04)
			var p := age / travel
			if p > 0.0 and p <= 1.0:
				_tracer(muzzle, target_pt, p, 2.0, Color(1.0, 0.8, 0.41))
			elif p > 1.0 and age - travel < 0.42:
				var ia := age - travel
				var uu := ia / 0.42
				# 曳光到位后的短余辉，逐步淡出并接上落点烟尘。
				if ia < 0.11:
					_tracer(muzzle, target_pt, 1.0, 2.0, Color(1.0, 0.8, 0.41), 1.0 - ia / 0.11)
				_smoke(target_pt + Vector2(0, -12.0 * uu) * k, (7.0 + 13.0 * uu) * k, 0.34 * pow(1.0 - uu, 1.15), Color(0.69, 0.63, 0.51))
				_ring_at(target_pt, (8.0 + 20.0 * uu) * k, Color(1.0, 0.86, 0.6, pow(1.0 - uu, 1.3) * 0.6), 1.6 * k)
	# 受击闪白与受弹震动
	var shake := Vector2.ZERO
	for at in shots:
		var atf: float = float(at)
		var age := t - atf - 0.22
		if age >= 0.0 and age < 0.4:
			shake += Vector2(sin(age * 58.0), cos(age * 47.0)) * 5.0 * k * exp(-age * 10.0)
	_flash_rect(C + shake, r * 1.35, flash_t * 0.5)


# ---------------------------------------------------------------- 场景 04b INS 场外炮兵阵地（地图左缘三炮群射）
## 炮组固定贴在地图贴图的左侧边缘；同格同时有 N 个离图炮兵单位开火时，按 id 排成 N 个三炮炮组。
func _offmap_lane_info(s: Dictionary) -> Vector2i:
	var hx := str(s.get("hx", ""))
	var ids: Array = []
	for sc in _scenes:
		if str(sc.get("kind", "")) == "offmap_arty" and str(sc.get("hx", "")) == hx:
			ids.append(int(sc.get("id", 0)))
	ids.sort()
	var li := ids.find(int(s.get("id", 0)))
	if li < 0:
		li = 0
	return Vector2i(li, maxi(1, ids.size()))


func _offmap_battery_anchor(C: Vector2, k: float, r: float, lane_off: float = 0.0) -> Vector2:
	if board == null or not board.has_method("screen_to_map"):
		return C + Vector2(-360.0, 80.0 + lane_off / maxf(k, 0.01)) * k
	var map_pt: Vector2 = board.screen_to_map(C)
	# 直接取地图贴图左边界（逻辑 x=0）在目标行高处的屏幕点，不吸附视口边缘。
	var edge_screen: Vector2 = board.map_to_screen(Vector2(0.0, map_pt.y))
	var bs: Vector2 = board.size
	var inward := maxf(r * 0.62, 26.0 * k)
	var edge_y := clampf(edge_screen.y + lane_off, r * 1.25, maxf(r * 1.25, bs.y - r * 1.25))
	return Vector2(edge_screen.x + inward, edge_y)


func _draw_offmap_arty(s: Dictionary, t: float) -> void:
	var hx := str(s.get("hx", ""))
	if not board.state.hexes.has(hx):
		return
	var C := _hc(hx)
	var r: float = _r()
	var k := r / 51.5
	var lane := _offmap_lane_info(s)
	var li := lane.x
	var cnt := lane.y
	var lane_off := (float(li) - float(cnt - 1) * 0.5) * r * 2.85
	var stagger := float(li) * 0.09
	var A := _offmap_battery_anchor(C, k, r, lane_off)
	var dir := (C - A).normalized()
	if dir.length() < 0.01:
		dir = Vector2.RIGHT
	var ang := dir.angle()
	var side := Vector2(-dir.y, dir.x)
	var fire_times := [0.05 + stagger, 0.26 + stagger, 0.47 + stagger]
	# 后开火的炮组弹道略短，各炮组炮弹在目标格几乎同时落地（炮群齐爆）
	var flight_t := 1.55 - stagger
	var offsets := [Vector2(-0.22, 0.10), Vector2(0.0, -0.18), Vector2(0.22, 0.14)]
	_hex_mark(C, t, Color(1.0, 0.52, 0.28, 0.66), r * 0.98, Color(1.0, 0.5, 0.25), 0.08, 2.2)
	for i in 3:
		var gp := A + side * (float(i) - 1.0) * r * 0.80
		var at: float = fire_times[i]
		var a := t - at
		var rec := 0.0
		if a >= 0.0 and a < 0.6:
			rec = exp(-a * 8.5) * (1.0 - exp(-a * 45.0))
		var base := gp - dir * 8.0 * rec * k
		# 炮位土垒与沙袋圈
		_soft_shadow(gp + Vector2(0, r * 0.10), r * 0.56, r * 0.26, 0.55)
		_ring_at(gp + Vector2(0, r * 0.08), r * 0.52, Color(0.60, 0.51, 0.35, 0.92), 4.2 * k, 0.55)
		for j in 8:
			var ba := TAU * float(j) / 8.0 + 0.35
			var bpos := gp + Vector2(cos(ba) * r * 0.52, r * 0.08 + sin(ba) * r * 0.52 * 0.55)
			draw_set_transform(bpos, ba, Vector2.ONE)
			draw_rect(Rect2(-r * 0.075, -r * 0.045, r * 0.15, r * 0.09), Color(0.47, 0.40, 0.27, 0.95), true)
			draw_rect(Rect2(-r * 0.075, -r * 0.045, r * 0.15, r * 0.09), Color(0.25, 0.21, 0.15, 0.8), false, 1.2 * k)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		# 防盾、炮轮与炮管
		var sh := base + dir * r * 0.12
		draw_set_transform(sh, ang, Vector2.ONE)
		draw_rect(Rect2(-5.0 * k, -r * 0.20, 10.0 * k, r * 0.40), Color(0.21, 0.23, 0.19), true)
		draw_rect(Rect2(-5.0 * k, -r * 0.20, 10.0 * k, r * 0.40), Color(0.08, 0.09, 0.07, 0.9), false, 1.4 * k)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		draw_circle(base, r * 0.17, Color(0.07, 0.07, 0.06, 0.96))
		draw_circle(base, r * 0.085, Color(0.29, 0.27, 0.22, 0.96))
		draw_line(base + dir * r * 0.12, base + dir * r * 0.90, Color(0.13, 0.14, 0.12), 6.4 * k, true)
		draw_line(base + dir * r * 0.14, base + dir * r * 0.86, Color(0.38, 0.40, 0.35), 2.0 * k, true)
		# 炮口焰与硝烟
		var muz := base + dir * r * 0.90
		if a >= 0.0 and a < 0.5:
			_muzzle(muz, ang, a, 0.24, 1.05, int(s["seed"]) + i * 5)
			for j in 5:
				var u := _cl((a - float(j) * 0.018) / 1.05)
				if u > 0.0:
					_smoke(muz + dir * (18.0 + 68.0 * u) * k + Vector2(0, -26.0 * u) * k,
						(10.0 + 26.0 * u) * k, 0.30 * pow(1.0 - u, 1.3), Color(0.76, 0.72, 0.63))
		# 单发炮弹
		var offv: Vector2 = offsets[i]
		offv = offv.rotated(float(li) * 0.7)
		var E := C + offv * r
		var S := muz
		var imp := at + flight_t
		if t >= at and t <= imp + 0.04:
			var u2 := _cl((t - at) / flight_t)
			var arc_h := (215.0 + float(i) * 12.0) * k
			var ctrl := Vector2(lerpf(S.x, E.x, 0.52), minf(S.y, E.y) - arc_h)
			for j in range(1, 12):
				var uj := u2 - float(j) * 0.026
				if uj <= 0.0:
					continue
				var pk := _bez2(S, ctrl, E, uj)
				_smoke(pk, (3.4 + float(j) * 1.0) * k, 0.16 * (1.0 - float(j) / 14.0), Color(0.88, 0.86, 0.8))
			var p := _bez2(S, ctrl, E, u2)
			var p0 := _bez2(S, ctrl, E, maxf(0.0, u2 - 0.025))
			var tang := (p - p0).angle()
			_glow(p, 12.5 * k, Color(1.0, 0.74, 0.3), 0.95)
			draw_line(p - Vector2.from_angle(tang) * 28.0 * k, p, Color(1.0, 0.82, 0.44, 0.82), 4.0 * k, true)
		# 落点爆炸
		var ia := t - imp
		if i == 0:
			_scorch(E, ia, 0.72)
		if ia >= 0.0 and ia < 1.8:
			_ring_at(E, r * (0.32 + 0.62 * _ease_out(ia / 0.6)), Color(1.0, 0.46, 0.24, 0.66 * (1.0 - ia / 1.8)), 2.0 * k)
		_explosion(E, ia, 0.92 + float(i % 2) * 0.06, int(s["seed"]) + 70 + i * 4)
		if ia >= 0.0 and ia < 0.5:
			_flash_rect(C, r * 1.32, exp(-ia * 11.5) * (0.42 if i == 0 else 0.30))


# ---------------------------------------------------------------- 场景 05 火炮射击
func _draw_arty(s: Dictionary, t: float) -> void:
	var hx := str(s.get("hx", ""))
	if not board.state.hexes.has(hx):
		return
	var C := _hc(hx)
	var r: float = _r()
	var k := r / 51.5
	var from_hx := str(s.get("from_hx", ""))
	var A := _hc(from_hx) if from_hx != "" else C + Vector2(-330, 110) * k
	if A.distance_to(C) < r * 1.5:
		A = C + Vector2(-330, 110) * k
	var ang := (C - A).angle()
	var fire_t := 0.08
	var impact_t := 1.60
	_hex_mark(C, t, Color(1.0, 0.52, 0.28, 0.66), r * 0.98, Color(1.0, 0.5, 0.25), 0.08, 2.2)
	# 炮口后坐、焰、烟
	var fa := t - fire_t
	var rec := 0.0
	if fa >= 0.0 and fa < 0.5:
		rec = exp(-fa * 9.0) * (1.0 - exp(-fa * 40.0))
		_muzzle(A + Vector2.from_angle(ang) * r * 0.58, ang, fa, 0.24, 1.0, int(s["seed"]))
		for j in 5:
			var u := _cl((fa - float(j) * 0.02) / 1.0)
			if u > 0.0:
				_smoke(A + Vector2.from_angle(ang) * (r * 0.5 + 60.0 * u * k) + Vector2(0, -30.0 * u) * k, (12.0 + 28.0 * u) * k, 0.28 * pow(1.0 - u, 1.3), Color(0.75, 0.7, 0.6))
		_ring_at(A + Vector2(0, 10) * k, (r * 0.3 + 70.0 * _ease_out(fa / 0.9) * k), Color(0.85, 0.8, 0.65, (1.0 - fa / 0.9) * 0.35), 2.4 * k)
	_counter(str(s.get("uid", "")), A - Vector2.from_angle(ang) * 8.0 * rec * k, r * 1.35, 0.0)
	# 弹道
	if t >= fire_t and t <= impact_t + 0.05:
		var u := _cl((t - fire_t) / (impact_t - fire_t))
		var S := A + Vector2.from_angle(ang) * r * 0.55
		var ctrl := Vector2(lerpf(S.x, C.x, 0.5), minf(S.y, C.y) - 190.0 * k)
		for j in range(1, 13):
			var uj := u - float(j) * 0.026
			if uj <= 0.0:
				continue
			var pk := _bez2(S, ctrl, C, uj)
			_smoke(pk, (3.0 + float(j) * 1.05) * k, 0.15 * (1.0 - float(j) / 15.0), Color(0.88, 0.86, 0.8))
		var p := _bez2(S, ctrl, C, u)
		_glow(p, 13.0 * k, Color(1.0, 0.74, 0.3), 0.95)
		draw_line(p - Vector2(10, 0).rotated(ang), p, Color(1.0, 0.83, 0.45, 0.8), 3.8 * k, true)
	# 落点爆炸
	var ia := t - impact_t
	_scorch(C, ia, 0.72)
	_explosion(C, ia, 1.18, int(s["seed"]) + 5)
	if ia >= 0.0 and ia < 0.5:
		_flash_rect(C, r * 1.35, exp(-ia * 12.0) * 0.55)


# ---------------------------------------------------------------- 场景 06 FJ Ju 87 三机编队俯冲（中心投弹 + 两翼扫射外围）
func _stuka_wing_geom(C: Vector2, k: float, wing: int, tau: float) -> Dictionary:
	var flight_t := 4.95
	var p0 := C + Vector2(620, -600) * k
	var p1 := C + Vector2(270, -240) * k
	var p2 := C + Vector2(-180, 200) * k
	var p3 := C + Vector2(-520, 600) * k
	var chord := (p3 - p0).normalized()
	var perp := Vector2(-chord.y, chord.x)
	var off := perp * (150.0 * k if wing == 0 else -150.0 * k)
	var u := _cl(tau / flight_t)
	var pos := _bez3(p0 + off, p1 + off, p2 + off, p3 + off, u)
	var d := _bez3d(p0, p1, p2, p3, u)
	var alpha := _cl(minf(tau / 0.24, (flight_t - tau) / 0.28))
	return {"pos": pos, "heading": d.angle(), "alpha": alpha, "active": tau >= 0.0 and tau < flight_t}


func _draw_stuka(s: Dictionary, t: float) -> void:
	var hx := str(s.get("hx", ""))
	if not board.state.hexes.has(hx):
		return
	var C := _hc(hx)
	var r: float = _r()
	var k := r / 51.5
	var p0 := C + Vector2(620, -600) * k
	var p1 := C + Vector2(270, -240) * k
	var p2 := C + Vector2(-180, 200) * k
	var p3 := C + Vector2(-520, 600) * k
	var flight_t := 4.95
	var release_t := 2.48
	var impact_t := 4.20
	var strafe_at := 1.22
	_hex_mark(C, t, Color(1.0, 0.52, 0.28, 0.66), r * 1.02, Color(1.0, 0.5, 0.25), 0.10, 2.4)
	var plane_pos := p0
	var heading := 1.0
	var plane_active := t <= flight_t
	if plane_active:
		var u := _cl(t / flight_t)
		plane_pos = _bez3(p0, p1, p2, p3, u)
		var d := _bez3d(p0, p1, p2, p3, u)
		heading = d.angle()
		# 环格坐标
	var nbrs := HexGrid.neighbors(hx)
	var ring: Array = []
	for nk in nbrs:
		if board.state.hexes.has(str(nk)):
			ring.append(_hc(str(nk)))
	if ring.is_empty():
		for i in 6:
			ring.append(C + Vector2.from_angle(deg_to_rad(30.0 + float(i) * 60.0)) * 1.732 * r)
	# 投弹下落
	var bomb_pos := Vector2.ZERO
	var bomb_vis := false
	if t >= release_t and t < impact_t:
		var drop_origin := _bez3(p0, p1, p2, p3, _cl(release_t / flight_t))
		var bu := _cl((t - release_t) / (impact_t - release_t))
		var ctrl := Vector2(lerpf(drop_origin.x, C.x, 0.5), lerpf(drop_origin.y, C.y, 0.5) - 30.0 * k)
		bomb_pos = _bez2(drop_origin, ctrl, C, bu * bu)
		bomb_vis = true
		_smoke(drop_origin, (5.0 + 12.0 * bu) * k, 0.24 * (1.0 - bu), Color(0.9, 0.87, 0.78))
	# 三机编队：中心机俯冲投弹，左右僚机沿两翼航路扫射外围六格。
	var chord := (p3 - p0).normalized()
	var perp := Vector2(-chord.y, chord.x)
	ring.sort_custom(func(a: Vector2, b: Vector2) -> bool:
		return (a - C).dot(perp) > (b - C).dot(perp))
	var rng := RandomNumberGenerator.new()
	rng.seed = int(s["seed"]) * 53 + 11
	var burst_tgts: Array = []
	for wi in ring.size():
		var rp0: Vector2 = ring[wi]
		var tg: Array = []
		for j in 4:
			tg.append(rp0 + Vector2(rng.randf_range(-0.5, 0.5), rng.randf_range(-0.4, 0.4)) * r)
		burst_tgts.append(tg)
	var half := int(ceil(float(ring.size()) * 0.5))
	for wi in ring.size():
		var wing := 0 if wi < half else 1
		var local := wi if wing == 0 else wi - half
		var b_start := (1.40 if wing == 0 else 1.52) + 0.28 * float(local)
		var b_end := b_start + 0.22
		for j in 4:
			var at := lerpf(b_start, b_end, float(j) / 3.0)
			var age := t - at
			if age < 0.0 or age > 0.62:
				continue
			var target_pt: Vector2 = (burst_tgts[wi] as Array)[j]
			var wg := _stuka_wing_geom(C, k, wing, at)
			var origin: Vector2 = wg["pos"]
			var ang_s: float = float(wg["heading"])
			var nose_w := origin + Vector2.from_angle(ang_s) * 38.0 * k
			# 机鼻/机翼枪口只朝机头前方开火：目标已落到机尾后方时不再出弹（禁止向后扫射）。
			if (target_pt - nose_w).dot(Vector2.from_angle(ang_s)) <= 4.0 * k:
				continue
			var pu := age / 0.12
			if pu <= 1.0:
				_muzzle(nose_w, ang_s, age, 0.08, 0.5, int(s["seed"]) + wi * 9 + j)
				_tracer(nose_w, target_pt, pu, 2.0, Color(1.0, 0.76, 0.36))
			else:
				var ia := age - 0.12
				var uu := ia / 0.5
				_smoke(target_pt + Vector2(0, -10.0 * uu) * k, (6.0 + 14.0 * uu) * k, 0.34 * pow(1.0 - uu, 1.2), Color(0.7, 0.64, 0.52))
				_ring_at(target_pt, (6.0 + 18.0 * _ease_out(uu)) * k, Color(1.0, 0.85, 0.58, (1.0 - uu) * 0.55), 1.5 * k)
	# 爆炸与焦痕
	var ia2 := t - impact_t
	_scorch(C, ia2, 1.0)
	_explosion(C, ia2, 1.5, int(s["seed"]) + 21)
	if ia2 >= 0.0 and ia2 < 0.6:
		_flash_rect(C, r * 1.5, exp(-ia2 * 11.0) * 0.6)
	# 飞机本体（俯冲段带轻微滚转）
	if plane_active:
		var u2 := _cl(t / flight_t)
		var alpha := minf(1.0, t / 0.2) * minf(1.0, (flight_t - t) / 0.25)
		var wob := sin(t * 2.4) * 0.04 + sin(u2 * 5.0) * 0.05
		_aircraft("ju87", plane_pos, heading + PI * 0.5 + wob, 170.0 * k, alpha, true, wob)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# 左右僚机（与中心机同向俯冲，占两翼航路）
	for wing in 2:
		var wgh := _stuka_wing_geom(C, k, wing, t)
		if bool(wgh["active"]) and float(wgh["alpha"]) > 0.01:
			var wobw := sin(t * 2.2 + float(wing) * 1.7) * 0.035 + sin(t * 4.1 + float(wing)) * 0.02
			_aircraft("ju87", wgh["pos"], float(wgh["heading"]) + PI * 0.5 + wobw, 158.0 * k, float(wgh["alpha"]), true, wobw)
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if bomb_vis:
		var ba := _bez2(Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, 0.0)
		var bp_prev := bomb_pos
		_bomb(bomb_pos, 1.15, 1.05 * k)


# ---------------------------------------------------------------- 场景 07/08 水平轰炸（He 111 / Ju 88 单格一弹）
func _draw_level_bomber(s: Dictionary, t: float, is_ju88: bool) -> void:
	var hx := str(s.get("hx", ""))
	if not board.state.hexes.has(hx):
		return
	var C := _hc(hx)
	var r: float = _r()
	var k := r / 51.5
	var drop_t := 2.35 if is_ju88 else 2.86
	var flight_t := 1.55 if is_ju88 else 1.80
	var impact_t := drop_t + flight_t
	var plane_dur := 5.4 if is_ju88 else 5.7
	var start_p := C + (Vector2(760, -260) if is_ju88 else Vector2(-760, -230)) * k
	var end_p := C + (Vector2(-760, 90) if is_ju88 else Vector2(760, 250)) * k
	_hex_mark(C, t, Color(1.0, 0.52, 0.28, 0.66), r * 0.98, Color(1.0, 0.5, 0.25), 0.08, 2.2)
	var dir := (end_p - start_p).normalized()
	dir = Vector2(-dir.x, dir.y)
	var plane_pos := start_p.lerp(end_p, _cl(t / plane_dur))
	var heading := (end_p - start_p).angle()
	# 投弹：从机腹沿惯性前抛再下坠
	if t >= drop_t and t < impact_t:
		var fp_at_drop := start_p.lerp(end_p, _cl(drop_t / plane_dur))
		var bu := _cl((t - drop_t) / flight_t)
		var ctrl := Vector2(lerpf(fp_at_drop.x, C.x, 0.5), minf(fp_at_drop.y, C.y) - 40.0 * k)
		var bp := _bez2(fp_at_drop, ctrl, C, bu * bu * (3.0 - 2.0 * bu) if false else bu)
		var prev_u := maxf(0.0, bu - 0.03)
		var bprev := _bez2(fp_at_drop, ctrl, C, prev_u)
		_bomb(bp, (bp - bprev).angle() + PI * 0.5, 1.0 * k)
		if bu < 0.4:
			_smoke(fp_at_drop, (5.0 + 10.0 * bu) * k, 0.22 * (1.0 - bu / 0.4), Color(0.91, 0.89, 0.82))
	# 目标爆炸
	var ia := t - impact_t
	_scorch(C, ia, 0.95)
	_explosion(C, ia, 1.34, int(s["seed"]) + 17)
	if ia >= 0.0 and ia < 0.6:
		_flash_rect(C, r * 1.45, exp(-ia * 11.0) * 0.55)
	# 飞机
	if t < plane_dur + 0.1:
		var alpha := minf(1.0, t / 0.2) * minf(1.0, (plane_dur - t) / 0.25)
		var wob := sin(t * 1.9) * 0.025
		var key := "ju88" if is_ju88 else "he111"
		var wid := 210.0 if is_ju88 else 232.0
		_aircraft(key, plane_pos, heading + PI * 0.5 + wob, wid * k, alpha, true, wob)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


# ---------------------------------------------------------------- 场景 08b FJ 盟军飞机（Fokker C-V/C-X/T-V/Blenheim 轰炸，D-XXI 扫射）
func _draw_fj_prop(plane_pos: Vector2, heading: float, width: float, alpha: float, engines: int, k: float) -> void:
	var fwd := Vector2.from_angle(heading)
	var side := Vector2.from_angle(heading + PI * 0.5)
	for ei in maxi(1, engines):
		var off := 0.0 if engines <= 1 else (float(ei) - 0.5) * width * 0.34
		var pp := plane_pos + fwd * width * 0.38 + side * off
		_ring_at(pp, width * 0.085, Color(0.86, 0.87, 0.82, 0.18 * alpha), 1.2 * k)


func _draw_fj_bomber(s: Dictionary, t: float, kind: String) -> void:
	var hx := str(s.get("hx", ""))
	if not board.state.hexes.has(hx):
		return
	var C := _hc(hx)
	var r: float = _r()
	var k := r / 51.5
	var cfg := _fj_cfg(kind)
	if cfg.is_empty():
		return
	var drop0 := float(cfg["drop"])
	var flight := float(cfg["flight"])
	var base_imp := drop0 + flight
	var n := maxi(1, int(cfg["bombs"]))
	var boom := float(cfg["boom"])
	_hex_mark(C, t, Color(1.0, 0.52, 0.28, 0.66), r * 0.98, Color(1.0, 0.5, 0.25), 0.08, 2.2)
	var rng := RandomNumberGenerator.new()
	rng.seed = int(s["seed"]) * 131 + 19
	var targets: Array = []
	# 航向与横向轴：多枚炸弹沿航向在目标格内排成一条弹串（一串炸弹）。
	var fdir: Vector2 = (Vector2(cfg["end"]) - Vector2(cfg["start"])).normalized()
	var fperp := Vector2(-fdir.y, fdir.x)
	for b in n:
		if n > 1:
			var along := lerpf(-0.72, 0.72, float(b) / float(n - 1))
			var across := rng.randf_range(-0.09, 0.09)
			var jit := Vector2(rng.randf_range(-0.035, 0.035), rng.randf_range(-0.035, 0.035)) * r
			targets.append(C + (fdir * along + fperp * across) * r + jit)
		else:
			targets.append(C + Vector2(rng.randf_range(-0.08, 0.08), rng.randf_range(-0.06, 0.06)) * r)
	# 扫射+投弹混合机型（FJ 3 点 T-V）：进场后先对目标格扫射，再投弹。
	if bool(cfg.get("strafe", false)):
		var st_n := int(cfg["strafe_n"])
		var st_t0 := float(cfg["strafe_t"])
		var st_gap := float(cfg["strafe_gap"])
		var srng := RandomNumberGenerator.new()
		srng.seed = int(s["seed"]) * 173 + 31
		var st_targets: Array = []
		for i in st_n:
			st_targets.append(C + Vector2(srng.randf_range(-0.52, 0.52), srng.randf_range(-0.42, 0.42)) * r)
		for i in st_n:
			var at := st_t0 + float(i) * st_gap
			var age := t - at
			if age < 0.0:
				continue
			var st_tgt: Vector2 = st_targets[i]
			var g_st := _fj_air_geom(kind, C, at, k)
			var origin: Vector2 = g_st["pos"]
			var fwd_st := Vector2.from_angle(float(g_st["heading"]))
			var nose_st := origin + fwd_st * float(cfg["width"]) * k * 0.24
			# 只允许朝机头前方的目标格开火，飞机越过目标格后不再向后扫射。
			if (st_tgt - nose_st).dot(fwd_st) <= 4.0 * k:
				continue
			var ang := (st_tgt - nose_st).angle()
			if age < 0.14:
				_muzzle(nose_st, ang, age, 0.07, 0.5, int(s["seed"]) + i * 3)
				_tracer(nose_st, st_tgt, _cl(age / 0.11), 2.0, Color(1.0, 0.76, 0.36))
			var sia := age - 0.11
			if sia >= 0.0 and sia < 0.55:
				var su := sia / 0.55
				_smoke(st_tgt + Vector2(0, -10.0 * su) * k, (5.0 + 13.0 * su) * k, 0.32 * pow(1.0 - su, 1.2), Color(0.70, 0.64, 0.52))
				_ring_at(st_tgt, (5.0 + 17.0 * _ease_out(su)) * k, Color(1.0, 0.85, 0.58, (1.0 - su) * 0.55), 1.4 * k, 0.62)
	# 投弹与各发落点爆炸
	for b in n:
		var drop_t := drop0 + 0.16 * float(b) if n > 1 else drop0
		var imp_t := base_imp + 0.16 * float(b) if n > 1 else base_imp
		var tgt: Vector2 = targets[b]
		if t >= drop_t and t < imp_t:
			var rel: Vector2 = _fj_air_geom(kind, C, drop_t, k).pos
			var bu := _cl((t - drop_t) / (imp_t - drop_t))
			var ctrl := Vector2(lerpf(rel.x, tgt.x, 0.5), minf(rel.y, tgt.y) - 42.0 * k)
			var bp := _bez2(rel, ctrl, tgt, bu)
			var bprev := _bez2(rel, ctrl, tgt, maxf(0.0, bu - 0.03))
			_bomb(bp, (bp - bprev).angle() + PI * 0.5, 0.98 * k)
			if bu < 0.38:
				_smoke(rel, (4.5 + 10.0 * bu) * k, 0.22 * (1.0 - bu / 0.38), Color(0.91, 0.89, 0.82))
		var ia := t - imp_t
		if b == 0:
			_scorch(tgt, ia, float(cfg["scorch"]))
		_explosion(tgt, ia, boom * (1.0 if b == 0 else 0.82), int(s["seed"]) + 17 + b * 5)
		if ia >= 0.0 and ia < 0.5:
			_flash_rect(tgt, r * (1.36 if b == 0 else 1.08), exp(-ia * 11.0) * (0.5 if b == 0 else 0.34))
	# 飞机本体
	var g := _fj_air_geom(kind, C, t, k)
	if bool(g["active"]) and float(g["alpha"]) > 0.01:
		var wob := sin(t * 1.9 + float(int(s["seed"]) % 7)) * 0.028
		var wid := float(g["width"])
		_aircraft(str(g["key"]), g["pos"], float(g["rot"]) + wob, wid, float(g["alpha"]), true, wob)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		_draw_fj_prop(g["pos"], float(g["heading"]), wid, float(g["alpha"]), int(cfg["engines"]), k)


func _draw_fj_strafe(s: Dictionary, t: float, kind: String) -> void:
	var hx := str(s.get("hx", ""))
	if not board.state.hexes.has(hx):
		return
	var C := _hc(hx)
	var r: float = _r()
	var k := r / 51.5
	var cfg := _fj_cfg(kind)
	if cfg.is_empty():
		return
	_hex_mark(C, t, Color(1.0, 0.52, 0.28, 0.62), r * 0.96, Color(1.0, 0.5, 0.25), 0.06, 2.0)
	var n := int(cfg["strafe_n"])
	var t0 := float(cfg["strafe_t"])
	var gap := float(cfg["strafe_gap"])
	var rng := RandomNumberGenerator.new()
	rng.seed = int(s["seed"]) * 173 + 31
	var targets: Array = []
	for i in n:
		targets.append(C + Vector2(rng.randf_range(-0.52, 0.52), rng.randf_range(-0.42, 0.42)) * r)
	for i in n:
		var at := t0 + float(i) * gap
		var age := t - at
		if age < 0.0:
			continue
		var tgt: Vector2 = targets[i]
		var g_st := _fj_air_geom(kind, C, at, k)
		var origin: Vector2 = g_st["pos"]
		var fwd_st := Vector2.from_angle(float(g_st["heading"]))
		var nose_st := origin + fwd_st * float(cfg["width"]) * k * 0.24
		# 枪口在机鼻/机翼：只对机头前方的目标格开火，飞过目标格后不再向后扫射。
		if (tgt - nose_st).dot(fwd_st) <= 4.0 * k:
			continue
		var ang := (tgt - nose_st).angle()
		if age < 0.14:
			_muzzle(nose_st, ang, age, 0.07, 0.5, int(s["seed"]) + i * 3)
			_tracer(nose_st, tgt, _cl(age / 0.11), 2.0, Color(1.0, 0.76, 0.36))
		var ia := age - 0.11
		if ia >= 0.0 and ia < 0.55:
			var uu := ia / 0.55
			_smoke(tgt + Vector2(0, -10.0 * uu) * k, (5.0 + 13.0 * uu) * k, 0.32 * pow(1.0 - uu, 1.2), Color(0.70, 0.64, 0.52))
			_ring_at(tgt, (5.0 + 17.0 * _ease_out(uu)) * k, Color(1.0, 0.85, 0.58, (1.0 - uu) * 0.55), 1.4 * k, 0.62)
	var g := _fj_air_geom(kind, C, t, k)
	if bool(g["active"]) and float(g["alpha"]) > 0.01:
		var wob := sin(t * 2.6 + 1.2) * 0.03
		var wid := float(g["width"])
		_aircraft(str(g["key"]), g["pos"], float(g["rot"]) + wob, wid, float(g["alpha"]), true, wob)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		_draw_fj_prop(g["pos"], float(g["heading"]), wid, float(g["alpha"]), int(cfg["engines"]), k)


# ---------------------------------------------------------------- 场景 10 ROS 火箭炮齐射（6 发）
func _draw_rocket(s: Dictionary, t: float) -> void:
	var hx := str(s.get("hx", ""))
	if not board.state.hexes.has(hx):
		return
	var C := _hc(hx)
	var r: float = _r()
	var k := r / 51.5
	var from_hx := str(s.get("from_hx", ""))
	var A := _hc(from_hx) if from_hx != "" else C + Vector2(-350, 60) * k
	if A.distance_to(C) < r * 1.6:
		A = C + Vector2(-350, 60) * k
	_hex_mark(C, t, Color(1.0, 0.52, 0.28, 0.66), r * 0.86, Color(1.0, 0.55, 0.24), 0.11, 2.4)
	var times := [0.14, 0.30, 0.46, 0.62, 0.78, 0.94]
	var flights := [1.68, 1.78, 1.86, 1.74, 1.82, 1.90]
	var scatter := [Vector2(-16, -8), Vector2(12, -14), Vector2(22, 6), Vector2(-22, 10), Vector2(-4, 14), Vector2(8, -2)]
	var dir := (C - A).normalized()
	for i in 6:
		var at: float = times[i]
		var fl: float = flights[i]
		var imp := at + fl
		var sc_i: Vector2 = scatter[i]
		var E := C + sc_i * k
		_scorch(E, t - imp, 0.62)
		if t >= imp and t < imp + 1.8:
			_ring_at(E, r * (0.35 + 0.6 * _ease_out((t - imp) / 0.6)), Color(1.0, 0.44, 0.24, 0.7 * (1.0 - (t - imp) / 1.8)), 2.0)
		var age := t - at
		if age >= 0.0 and age < 0.13:
			_muzzle(A + dir * r * 0.55, (E - A).angle() + (0.08 if i % 2 else -0.08), age, 0.13, 0.68, int(s["seed"]) + i)
		if age >= 0.0 and age < 1.3:
			var uu := _cl(age / 1.3)
			for j in 4:
				_smoke(A + dir * (22.0 + float(j) * 10.0 + 28.0 * uu) * k + Vector2(0, -8.0 - 12.0 * uu - float(j) * 3.0) * k, (9.0 + 22.0 * uu + float(j) * 2.0) * k, 0.26 * pow(1.0 - uu, 1.2) * (1.0 - float(j) * 0.12), Color(0.77, 0.71, 0.61))
		# 火箭弹拖尾
		if age >= 0.0 and age <= fl + 0.02:
			var u := _cl(age / fl)
			var S := A + dir * r * 0.62
			var ctrl := Vector2((S.x + E.x) * 0.5 + 24.0 * k, minf(S.y, E.y) - (200.0 + float((i * 17) % 3) * 12.0) * k)
			for j in range(1, 10):
				var uj := u - float(j) * 0.032
				if uj <= 0.0:
					continue
				var pk := _bez2(S, ctrl, E, uj)
				_smoke(pk, (3.4 + float(j) * 0.85) * k, 0.24 * (1.0 - float(j) / 11.0), Color(0.9, 0.87, 0.8))
			var p := _bez2(S, ctrl, E, u)
			var p0 := _bez2(S, ctrl, E, maxf(0.0, u - 0.025))
			var ra := (p - p0).angle()
			_glow(p, (12.0 + 6.0 * sin(u * PI)) * k, Color(1.0, 0.72, 0.3), 0.95)
			draw_line(p - Vector2.from_angle(ra) * (28.0 + 10.0 * sin(u * PI)) * k, p, Color(1.0, 0.8, 0.45, 0.85), 4.2 * k, true)
		# 爆炸
		_explosion(E, t - imp, 0.74 + float(i % 3) * 0.06, int(s["seed"]) + 40 + i)
	_counter(str(s.get("uid", "")), A - dir * 6.0 * k * _rocket_recoil(t, times), r * 1.35, 0.0)
	if t >= 1.82 and t < 2.7:
		_flash_rect(C, r * 1.35, exp(-(t - 1.82) * 8.0) * 0.45)


func _rocket_recoil(t: float, times: Array) -> float:
	var rec := 0.0
	for at in times:
		var a := t - float(at)
		if a >= 0.0 and a < 0.26:
			rec = maxf(rec, exp(-a * 17.0))
	return rec


# ---------------------------------------------------------------- 场景 11 INS 重炮群（三门六发）
func _draw_heavy(s: Dictionary, t: float) -> void:
	var hx := str(s.get("hx", ""))
	if not board.state.hexes.has(hx):
		return
	var C := _hc(hx)
	var r: float = _r()
	var k := r / 51.5
	var from_hx := str(s.get("from_hx", ""))
	var A := _hc(from_hx) if from_hx != "" else C + Vector2(-420, 80) * k
	if A.distance_to(C) < r * 1.8:
		A = C + Vector2(-420, 80) * k
	_hex_mark(C, t, Color(1.0, 0.52, 0.28, 0.66), r * 0.86, Color(1.0, 0.55, 0.24), 0.11, 2.4)
	var guns := [A + Vector2(-70, 40) * k, A + Vector2(35, 90) * k, A + Vector2(-20, 150) * k]
	var shells := [
		{"g": 0, "at": 0.15, "flight": 1.60, "ox": -16, "oy": -10, "scale": 0.96},
		{"g": 1, "at": 0.28, "flight": 1.68, "ox": 14, "oy": -14, "scale": 0.84},
		{"g": 2, "at": 0.39, "flight": 1.66, "ox": 20, "oy": 10, "scale": 0.90},
		{"g": 0, "at": 1.20, "flight": 1.62, "ox": -20, "oy": 12, "scale": 0.90},
		{"g": 1, "at": 1.33, "flight": 1.72, "ox": 2, "oy": 18, "scale": 0.86},
		{"g": 2, "at": 1.44, "flight": 1.70, "ox": 8, "oy": -4, "scale": 0.84},
	]
	var uid := str(s.get("uid", ""))
	for gi in 3:
		var gp: Vector2 = guns[gi]
		var dir := (C - gp).normalized()
		var rec := 0.0
		for sh in shells:
			if int(sh["g"]) != gi:
				continue
			var a := t - float(sh["at"])
			if a >= 0.0 and a < 0.5:
				rec = maxf(rec, exp(-a * 8.5) * (1.0 - exp(-a * 50.0)))
			if a >= 0.0 and a < 0.24:
				_muzzle(gp + dir * r * 0.55, dir.angle(), a, 0.24, 1.15, int(s["seed"]) + gi * 7 + int(round(float(sh["at"]) * 10.0)))
		_counter(uid, gp - dir * 7.0 * rec * k, r * 1.35, 0.0)
	for i in shells.size():
		var sh: Dictionary = shells[i]
		var gi := int(sh["g"])
		var gp2: Vector2 = guns[gi]
		var S: Vector2 = gp2 + Vector2.from_angle((C - gp2).angle()) * r * 0.55
		var E := C + Vector2(float(sh["ox"]), float(sh["oy"])) * k
		var at := float(sh["at"])
		var fl := float(sh["flight"])
		var imp := at + fl
		_scorch(E, t - imp, 0.72)
		if t >= at and t <= imp + 0.03:
			var u := _cl((t - at) / fl)
			var ctrl := Vector2(lerpf(S.x, E.x, 0.56), minf(S.y, E.y) - (238.0 + float(gi) * 14.0) * k)
			for j in range(1, 9):
				var uj := u - float(j) * 0.026
				if uj <= 0.0:
					continue
				var pk := _bez2(S, ctrl, E, uj)
				_smoke(pk, (4.0 + float(j) * 0.95) * k, 0.22 * (1.0 - float(j) / 10.0), Color(0.88, 0.86, 0.8))
			var p := _bez2(S, ctrl, E, u)
			var p0 := _bez2(S, ctrl, E, maxf(0.0, u - 0.03))
			var ang := (p - p0).angle()
			_glow(p, (15.0 + 7.0 * sin(u * PI)) * k, Color(1.0, 0.74, 0.3), 0.95)
			draw_line(p - Vector2.from_angle(ang) * (34.0 + 12.0 * sin(u * PI)) * k, p, Color(1.0, 0.78, 0.42, 0.85), 5.2 * k, true)
		_explosion(E, t - imp, float(sh["scale"]), int(s["seed"]) + 60 + i)
		if t - imp >= 0.0 and t - imp < 0.55:
			_flash_rect(C, r * 1.4, exp(-(t - imp) * 12.0) * 0.4)


# ---------------------------------------------------------------- 场景 12-14 多机随机方向单格空袭
func _flight_pos(fl: Dictionary, s: float) -> Dictionary:
	var u := (s + float(fl["d0"])) / (float(fl["d0"]) + float(fl["d1"]))
	var t := float(fl["t0"]) + _cl(u) * float(fl["dur"])
	var ang := float(fl["ang"])
	var dir := Vector2.from_angle(ang)
	var perp := Vector2(-dir.y, dir.x)
	var uu := _cl((t - float(fl["t0"])) / float(fl["dur"]))
	var s2 := lerpf(-float(fl["d0"]), float(fl["d1"]), uu)
	var lat := float(fl["lat"]) + float(fl["bend"]) * sin(uu * PI)
	return {"t": t, "s": s2, "u": uu, "ang": ang, "dir": dir, "perp": perp, "lat": lat,
		"x": dir.x * s2 + perp.x * lat, "y": dir.y * s2 + perp.y * lat}


func _build_air(s: Dictionary) -> void:
	if s.has("built"):
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = int(s["seed"]) * 197 + 3
	var kind := str(s["kind"])
	var plane := str(s.get("plane", ""))
	# 每次空袭事件只出一架飞机；玩家点了几枚空袭就会触发几个事件，各架从随机方向进场。
	var base_ang := rng.randf() * TAU
	var flights: Array = []
	if kind == "insair":
		if plane == "p47":
			flights.append({"plane": "p47", "width": 160.0, "ang": base_ang,
				"d0": 760.0 + rng.randf() * 30.0, "d1": 560.0, "lat": rng.randf_range(-24.0, 24.0), "bend": rng.randf_range(-14.0, 14.0),
				"t0": 0.10, "dur": 2.55, "sRel": -170.0,
				"bombs": {"count": 1, "gap": 0.0, "flight": 1.30, "scale": 0.98,
					"offsets": [Vector2(rng.randf_range(-12, 12), rng.randf_range(-10, 10))]}})
		elif plane == "bf109":
			flights.append({"plane": "bf109", "width": 152.0, "ang": base_ang,
				"d0": 780.0, "d1": 540.0, "lat": rng.randf_range(-26.0, 26.0), "bend": rng.randf_range(-14.0, 14.0),
				"t0": 0.10, "dur": 2.35, "sRel": -170.0,
				"bombs": {"count": 1, "gap": 0.0, "flight": 1.16, "scale": 0.86,
					"offsets": [Vector2(rng.randf_range(-12, 12), rng.randf_range(-10, 10))]}})
		else:
			flights.append({"plane": "typhoon", "width": 152.0, "ang": base_ang,
				"d0": 780.0 + rng.randf() * 20.0, "d1": 580.0, "lat": rng.randf_range(-28.0, 28.0), "bend": rng.randf_range(-12.0, 12.0),
				"t0": 0.18, "dur": 2.65, "sRel": -190.0,
				"rockets": {"count": 4, "gap": 0.055, "flight": 0.74, "scale": 0.62,
					"offsets": [Vector2(-20, -10), Vector2(6, -16), Vector2(18, 8), Vector2(-8, 12)]}})
	elif kind == "rosair":
		var is_il2 := plane == "il2"
		flights.append({"plane": "il2" if is_il2 else "bf109", "width": 176.0 if is_il2 else 152.0, "ang": base_ang,
			"d0": 800.0 + rng.randf() * 20.0, "d1": 540.0, "lat": rng.randf_range(-26.0, 26.0), "bend": rng.randf_range(-12.0, 12.0),
			"t0": 0.12, "dur": 2.5, "sRel": -190.0,
			"bombs": {"count": 1, "gap": 0.0, "flight": 1.28, "scale": 0.92,
				"offsets": [Vector2(rng.randf_range(-14, 14), rng.randf_range(-10, 10))]},
			"strafe": {"count": 8, "gap": 0.075, "delay": 0.28}})
	else:
		# AFB：普通空袭＝扫射＋投弹；拆分空袭（1.9b 拆分子）只有扫射、不投弹。
		var is_break := bool(s.get("breakdown", false))
		var af: Dictionary = {"plane": plane, "width": 152.0 if not is_break else 156.0, "ang": base_ang,
			"d0": 780.0 + rng.randf() * 20.0, "d1": 540.0, "lat": rng.randf_range(-26.0, 26.0),
			"bend": rng.randf_range(-14.0, 14.0), "t0": 0.10, "dur": 2.35, "sRel": -170.0,
			"strafe": {"count": 12 if is_break else 8, "gap": 0.075, "delay": 0.20 if is_break else 0.26}}
		if not is_break:
			af["bombs"] = {"count": 1, "gap": 0.0, "flight": 1.16, "scale": 0.86,
				"offsets": [Vector2(rng.randf_range(-12, 12), rng.randf_range(-10, 10))]}
		flights.append(af)
	s["flights"] = flights
	var impacts: Array = []
	var bombs: Array = []
	var rockets: Array = []
	var strafes: Array = []
	for fi in flights.size():
		var fl: Dictionary = flights[fi]
		if fl.has("rockets"):
			var rk: Dictionary = fl["rockets"]
			var info := _flight_pos(fl, float(fl["sRel"]))
			for k in int(rk["count"]):
				var at := float(info["t"]) + float(k) * float(rk["gap"])
				var off: Vector2 = rk["offsets"][k % rk["offsets"].size()]
				var flight := float(rk["flight"]) + float(k % 2) * 0.04
				var seed_i := int(s["seed"]) + fi * 40 + k
				rockets.append({"fl": fi, "at": at, "flight": flight, "off": off, "seed": seed_i, "scale": float(rk["scale"])})
				impacts.append({"at": at + flight, "off": off, "scale": float(rk["scale"]) * 0.92, "seed": seed_i + 5000, "scorch": 0.55})
		if fl.has("bombs"):
			var bm: Dictionary = fl["bombs"]
			var info2 := _flight_pos(fl, float(fl["sRel"]))
			for k in int(bm["count"]):
				var at2 := float(info2["t"]) + float(k) * float(bm["gap"])
				var off2: Vector2 = bm["offsets"][k % bm["offsets"].size()] * 0.9
				bombs.append({"fl": fi, "at": at2, "flight": float(bm["flight"]), "off": off2,
					"seed": int(s["seed"]) + fi * 40 + k + 20, "scale": float(bm["scale"])})
				impacts.append({"at": at2 + float(bm["flight"]), "off": off2, "scale": float(bm["scale"]), "seed": int(s["seed"]) + fi * 40 + k + 20 + 5000, "scorch": 0.85})
		if fl.has("strafe"):
			var st: Dictionary = fl["strafe"]
			# 所有扫射必须在飞机飞过目标格之前、朝机头前方目标格打出；提前到更远的进场点开火，
			# 并按“到达目标格前的剩余时间”压缩弹距，避免越过后向后扫射。
			var st_from := -330.0
			var info3 := _flight_pos(fl, st_from)
			var pass_dt := (-st_from) / (float(fl["d0"]) + float(fl["d1"])) * float(fl["dur"])
			var max_fire := maxf(0.08, pass_dt - 0.14)
			var st_count := int(st["count"])
			var gap_eff := minf(float(st["gap"]), maxf(0.015, (max_fire - 0.02) / float(maxi(1, st_count - 1))))
			var start_t := float(info3["t"]) + 0.02
			for k in st_count:
				var at3 := start_t + float(k) * gap_eff
				var ang3 := float(k) * 2.399 + float(fi) * 0.8
				var d3 := sqrt(fmod(float(k) * 0.37 + float(fi) * 0.19, 1.0)) * 29.0
				strafes.append({"fl": fi, "at": at3, "flight": 0.09, "off": Vector2.from_angle(ang3) * d3,
					"seed": int(s["seed"]) + fi * 40 + k + 70})
	s["impacts"] = impacts
	s["bombs"] = bombs
	s["rockets"] = rockets
	s["strafes"] = strafes
	s["built"] = true


func _draw_air_strike(s: Dictionary, t: float) -> void:
	var hx := str(s.get("hx", ""))
	if not board.state.hexes.has(hx):
		return
	_build_air(s)
	var C := _hc(hx)
	var r: float = _r()
	var k := r / 51.5
	var flights: Array = s["flights"]
	_hex_mark(C, t, Color(1.0, 0.52, 0.28, 0.66), r * 0.92, Color(1.0, 0.55, 0.24), 0.11, 2.4)
	# 目标受弹震动/闪白
	var flash := 0.0
	var shake := Vector2.ZERO
	for it in s["impacts"]:
		var a := t - float(it["at"])
		if a >= 0.0 and a < 0.5:
			flash = maxf(flash, exp(-a * 13.0))
			if a < 0.45:
				shake += Vector2(sin(a * 44.0), cos(a * 38.0)) * 6.0 * k * exp(-a * 7.0)
		_scorch(C + it["off"] * k, a, float(it["scorch"]))
	# 扫射（先画）
	for st in s["strafes"]:
		var age := t - float(st["at"])
		if age < 0.0 or age > 0.9:
			continue
		var fl: Dictionary = flights[int(st["fl"])]
		var fp := _flight_pos(fl, _s_at_t(fl, float(st["at"])))
		var target_pt: Vector2 = C + st["off"] * k
		var nose: Vector2 = C + Vector2(float(fp["x"]), float(fp["y"])) * k + Vector2.from_angle(float(fp["ang"])) * 34.0 * k
		# 机头/机翼枪口只能向前扫射：目标在机尾后方时这一发不画（禁止越过目标格向后扫射）。
		if (target_pt - nose).dot(Vector2(float(fp["dir"].x), float(fp["dir"].y))) <= 6.0 * k:
			continue
		var aim3 := (target_pt - nose).angle()
		var u := _cl(age / float(st["flight"]))
		if u < 1.0:
			_tracer(nose, target_pt, u, 1.9, Color(1.0, 0.77, 0.38))
			_muzzle(nose, aim3, age, 0.07, 0.32, int(st["seed"]))
		else:
			var ia := age - 0.09
			if ia < 0.55:
				var uu := _cl(ia / 0.55)
				if ia < 0.12:
					_muzzle(target_pt + Vector2(0, 4) * k, float(st["seed"]) * 1.3, ia, 0.12, 0.34, int(st["seed"]) + 3)
				for j in 2:
					var rr := RandomNumberGenerator.new()
					rr.seed = int(st["seed"]) * 17 + j * 5
					_smoke(target_pt + Vector2((rr.randf() - 0.5) * 16.0, -6.0 - rr.randf() * 16.0 * uu + 4.0) * k, (4.0 + 11.0 * uu) * k, 0.36 * pow(1.0 - uu, 1.3), Color(0.69, 0.62, 0.51))
	# 地面爆炸（压在飞机下面）
	for it in s["impacts"]:
		_explosion(C + it["off"] * k, t - float(it["at"]), float(it["scale"]), int(it["seed"]))
	# 航弹
	for b in s["bombs"]:
		var age2 := t - float(b["at"])
		if age2 < 0.0 or age2 > float(b["flight"]) + 0.03:
			continue
		var fl2: Dictionary = flights[int(b["fl"])]
		var fp2 := _flight_pos(fl2, _s_at_t(fl2, float(b["at"])))
		var start := C + Vector2(float(fp2["x"]), float(fp2["y"])) * k + Vector2.from_angle(float(fp2["ang"])) * 14.0 * k
		var dst: Vector2 = C + b["off"] * k
		var ctrl := Vector2((start.x + dst.x) * 0.5 - 14.0 * k, (start.y + dst.y) * 0.5 + 40.0 * k)
		if age2 < 0.4:
			_smoke(start, (6.0 + 9.0 * age2) * k, 0.24 * (1.0 - age2 / 0.4), Color(0.91, 0.89, 0.82))
		var u2 := _cl(age2 / float(b["flight"]))
		if u2 < 1.0:
			for j in range(1, 5):
				var uj := u2 - float(j) * 0.04
				if uj > 0.0:
					var pk := _bez2(start, ctrl, dst, uj)
					_smoke(pk, (2.4 + float(j) * 0.6) * k, 0.12 * (1.0 - float(j) / 6.0), Color(0.94, 0.91, 0.85))
			var p := _bez2(start, ctrl, dst, u2)
			var dd := _bez2(start, ctrl, dst, minf(1.0, u2 + 0.02)) - p
			_bomb(p, (dd.angle() if dd.length() > 0.01 else PI * 0.5) + PI * 0.5, (0.85 + 0.34 * u2) * k)
	# 火箭弹
	for rk in s["rockets"]:
		var age3 := t - float(rk["at"])
		if age3 < 0.0 or age3 > float(rk["flight"]) + 0.03:
			continue
		var fl3: Dictionary = flights[int(rk["fl"])]
		var fp3 := _flight_pos(fl3, _s_at_t(fl3, float(rk["at"])))
		var S: Vector2 = C + Vector2(float(fp3["x"]), float(fp3["y"])) * k + Vector2.from_angle(float(fp3["ang"])) * 30.0 * k
		var dst2: Vector2 = C + rk["off"] * k
		var ctrl2 := Vector2((S.x + dst2.x) * 0.5 + 8.0 * k, (S.y + dst2.y) * 0.5 - 12.0 * k)
		var u3 := _cl(age3 / float(rk["flight"]))
		for j in range(1, 8):
			var uj2 := u3 - float(j) * 0.036
			if uj2 <= 0.0:
				continue
			var pk2 := _bez2(S, ctrl2, dst2, uj2)
			_smoke(pk2, (3.0 + float(j) * 0.72) * k, 0.22 * (1.0 - float(j) / 9.0), Color(0.89, 0.87, 0.82))
		var p2 := _bez2(S, ctrl2, dst2, u3)
		var p0 := _bez2(S, ctrl2, dst2, maxf(0.0, u3 - 0.025))
		_glow(p2, (10.0 + 5.0 * sin(u3 * PI)) * k, Color(1.0, 0.72, 0.3), 0.95)
		if p2.distance_to(p0) > 0.5:
			draw_line(p2 - Vector2.from_angle((p2 - p0).angle()) * (24.0 + 8.0 * sin(u3 * PI)) * k, p2, Color(1.0, 0.8, 0.45, 0.85), 3.8 * k, true)
	# 飞机编队
	for fi in flights.size():
		var fl4: Dictionary = flights[fi]
		var tt := t
		if tt < float(fl4["t0"]) or tt > float(fl4["t0"]) + float(fl4["dur"]):
			continue
		var u4 := (tt - float(fl4["t0"])) / float(fl4["dur"])
		var dir := Vector2.from_angle(float(fl4["ang"]))
		var perp := Vector2(-dir.y, dir.x)
		var s4 := lerpf(-float(fl4["d0"]), float(fl4["d1"]), _cl(u4))
		var lat := float(fl4["lat"]) + float(fl4["bend"]) * sin(_cl(u4) * PI)
		var pos: Vector2 = C + (dir * s4 + perp * lat) * k
		var alpha := minf(1.0, (tt - float(fl4["t0"])) / 0.18) * minf(1.0, (float(fl4["t0"]) + float(fl4["dur"]) - tt) / 0.18)
		var rot := float(fl4["ang"]) + PI * 0.5
		_aircraft(str(fl4["plane"]), pos, rot, float(fl4["width"]) * k, _cl(alpha), true, sin(t * 2.2 + float(fi)) * 0.04)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		# 螺旋桨盘
		_ring_at(pos + Vector2.from_angle(float(fl4["ang"])) * float(fl4["width"]) * 0.39 * k, float(fl4["width"]) * 0.15 * k, Color(0.93, 0.95, 0.87, 0.16 * _cl(alpha)), 1.4 * k, 0.22)
	if flash > 0.02:
		_flash_rect(C + shake, r * 1.4, flash * 0.55)


func _s_at_t(fl: Dictionary, t: float) -> float:
	var u := _cl((t - float(fl["t0"])) / float(fl["dur"]))
	return lerpf(-float(fl["d0"]), float(fl["d1"]), u)


# ---------------------------------------------------------------- 空降落地收束 / 战后挺进
func _draw_arrive(s: Dictionary, t: float) -> void:
	var hx := str(s.get("hx", ""))
	if not board.state.hexes.has(hx):
		return
	var C := _hc(hx)
	var r: float = _r()
	var k := r / 51.5
	var w := maxf(14.0, r * 1.35)
	var uid := str(s.get("uid", ""))
	var a := _cl(t / 0.75)
	if a < 1.0:
		_ring_at(C + Vector2(0, r * 0.22), r * (0.34 + 1.05 * _ease_out(a)),
			Color(0.82, 0.94, 0.60, (1.0 - a) * 0.8 * (1.0 - a)), maxf(1.4, 3.0 * k), 0.42)
		_dust(C + Vector2(0, r * 0.18), t, int(s.get("seed", 1)) + 3, k * 0.75, 0.8, 9, 0.75)
	var pop := _cl(t / 0.36)
	if pop < 1.0:
		var sc := lerpf(1.14, 1.0, _ease_out(pop))
		_counter(uid, C, w * sc, 0.0, _cl(pop / 0.5))


# ---------------------------------------------------------------- 场景 22 战后挺进
func _draw_advance(s: Dictionary, t: float) -> void:
	var hx := str(s.get("hx", ""))
	var from_hx := str(s.get("from_hx", ""))
	if not board.state.hexes.has(hx) or not board.state.hexes.has(from_hx):
		return
	var A := _hc(from_hx)
	var B := _hc(hx)
	var r: float = _r()
	var k := r / 51.5
	var w := maxf(14.0, r * 1.35)
	var uid := str(s.get("uid", ""))
	var cat := _march_category(uid)
	var heavy := cat == "tank" or cat == "ship"
	var u := _cl(t / ADV_TRAVEL)
	var e := u * u * (3.0 - 2.0 * u)
	var dirv := (B - A).normalized()
	if dirv == Vector2.ZERO:
		dirv = Vector2.RIGHT
	var perp := Vector2(-dirv.y, dirv.x)
	var p := A.lerp(B, e)
	if u < 1.0:
		# 目标格提示 + 算子滑入 + 贴地影
		_hex_mark(B, t, Color(1.0, 0.86, 0.48, 0.75), r * 0.95, Color(1.0, 0.8, 0.36), 0.08, 2.4)
		var hop := -sin(e * PI) * r * (0.10 if heavy else 0.075)
		var draw_p := p + Vector2(0, hop)
		_soft_shadow(p + Vector2(0, r * 0.20), w * 0.46, w * 0.17, 0.26 + 0.10 * absf(sin(e * PI)))
		# 尾随扬尘
		for j in 5:
			var uj := e - float(j + 1) * 0.105
			if uj <= 0.0:
				continue
			var age := (e - uj) * ADV_TRAVEL
			var pj := A.lerp(B, uj) + perp * (sin(float(j) * 2.1 + float(s.get("id", 0))) * r * 0.10)
			_dust(pj + Vector2(0, r * 0.14), age, int(s.get("seed", 1)) + j * 9,
				k * (0.78 if heavy else 0.52), 0.55, 6, 0.55)
		# 速度线
		var spd := sin(e * PI)
		if spd > 0.08:
			for li in [-1.0, 0.0, 1.0]:
				var lf: float = float(li)
				var off := perp * lf * w * 0.28
				var ln := w * (0.65 + 0.25 * spd) * (0.6 + 0.4 * absf(lf))
				var stt := p - dirv * (w * 0.48) + off
				draw_line(stt, stt - dirv * ln, Color(1.0, 0.93, 0.74, 0.34 * spd), maxf(1.0, 1.8 * k), true)
		var rot := clampf(dirv.x * 0.16 * spd, -0.18, 0.18)
		_counter(uid, draw_p, w, rot)
		# 行进箭头
		var au := _cl(u * 1.1)
		var ap := A.lerp(B, au)
		for ci in 2:
			var cp := ap - dirv * float(ci) * w * 0.24
			var al := (0.55 - float(ci) * 0.22) * spd
			if al > 0.02:
				var c1 := cp + dirv * w * 0.14
				var c2 := cp - dirv * w * 0.02 + perp * w * 0.13
				var c3 := cp - dirv * w * 0.02 - perp * w * 0.13
				draw_polyline(PackedVector2Array([c2, c1, c3]), Color(1.0, 0.9, 0.62, al), maxf(1.2, 2.0 * k), true)
	# 落位冲击环与扬尘
	var ta := t - ADV_TRAVEL
	if ta >= 0.0:
		var aa := _cl(ta / 0.38)
		if aa < 1.0:
			_ring_at(B + Vector2(0, r * 0.20), r * (0.34 + 0.85 * _ease_out(aa)),
				Color(1.0, 0.88, 0.56, (1.0 - aa) * 0.75), maxf(1.4, 2.8 * k), 0.42)
			_dust(B + Vector2(0, r * 0.16), ta, int(s.get("seed", 1)) + 31,
				k * (0.9 if heavy else 0.62), 0.85, 10, 0.85)


# ---------------------------------------------------------------- 场景 15-18 / 21 FJ 防空与舰载防空
func _aa_spec(tier: int) -> Dictionary:
	# 只保留三档：1 高射机枪 / 2 小口径速射防空炮 / 3 中口径防空炮。
	match tier:
		1: return {"dur": 5.9, "burst": [0.45, 1.47, 2.49, 3.51], "per": 8, "gap": 0.068, "flight": 0.11, "spread": 26.0, "tw": 1.7, "col": Color(1.0, 0.886, 0.55), "flash": 0.42, "burstSize": 0.0, "recoil": 0.9}
		2: return {"dur": 6.2, "burst": [0.45, 1.55, 2.65, 3.75], "per": 8, "gap": 0.095, "flight": 0.17, "spread": 34.0, "tw": 2.8, "col": Color(1.0, 0.745, 0.345), "flash": 0.6, "burstSize": 0.58, "recoil": 1.6}
		3: return {"dur": 6.3, "fire": [0.55, 1.55, 2.55, 3.55], "flight": 0.55, "spread": 30.0, "tw": 3.6, "col": Color(1.0, 0.62, 0.26), "flash": 1.4, "burstSize": 1.0, "recoil": 4.2}
	return {}


func _path_tex(path: String) -> Texture2D:
	if path == "":
		return null
	var key := "path:" + path
	if _tex.has(key):
		return _tex[key] as Texture2D
	var t: Texture2D = null
	if ResourceLoader.exists(path):
		var res = load(path)
		if res is Texture2D:
			t = res
	if t == null:
		var abs := ProjectSettings.globalize_path(path)
		if FileAccess.file_exists(abs):
			var img := Image.load_from_file(abs)
			if img != null:
				t = ImageTexture.create_from_image(img)
	_tex[key] = t
	return t


func _air_stuka_at(C: Vector2, tau: float, k: float) -> Dictionary:
	var p0 := C + Vector2(620, -600) * k
	var p1 := C + Vector2(270, -240) * k
	var p2 := C + Vector2(-180, 200) * k
	var p3 := C + Vector2(-520, 600) * k
	var u := _cl(tau / 4.95)
	var pos := _bez3(p0, p1, p2, p3, u)
	var heading := _bez3d(p0, p1, p2, p3, u).angle()
	var alpha := _cl(minf(tau / 0.2, (4.95 - tau) / 0.25))
	return {"pos": pos, "rot": heading + PI * 0.5, "width": 170.0 * k,
		"alpha": alpha, "active": tau >= 0.0 and tau < 4.95, "key": "ju87", "mode": "plane"}


func _air_level_at(C: Vector2, tau: float, k: float, is_ju88: bool) -> Dictionary:
	var plane_dur := 5.4 if is_ju88 else 5.7
	var start_p := C + (Vector2(760, -260) if is_ju88 else Vector2(-760, -230)) * k
	var end_p := C + (Vector2(-760, 90) if is_ju88 else Vector2(760, 250)) * k
	var pu := _cl(tau / plane_dur)
	var pos := start_p.lerp(end_p, pu)
	var heading := (end_p - start_p).angle()
	var alpha := _cl(minf(tau / 0.2, (plane_dur - tau) / 0.25))
	return {"pos": pos, "rot": heading + PI * 0.5,
		"width": (210.0 if is_ju88 else 232.0) * k, "alpha": alpha,
		"active": tau >= 0.0 and tau < plane_dur, "key": ("ju88" if is_ju88 else "he111"), "mode": "plane"}


func _air_ju52_at(C: Vector2, tau: float, k: float) -> Dictionary:
	var touch := 2.55
	var stop := 4.05
	var p0 := C + Vector2(-775, -450) * k
	var p1 := C + Vector2(-430, -335) * k
	var p2 := C + Vector2(-170, -160) * k
	var p3 := C + Vector2(-35, -32) * k
	var endp := C + Vector2(60, 48) * k
	var pos := p0
	var rot := 0.6
	var sc := 0.68
	var persist := 1.0
	if tau < touch:
		var air_u := _cl(tau / touch)
		pos = _bez3(p0, p1, p2, p3, air_u)
		var d := _bez3d(p0, p1, p2, p3, air_u)
		rot = d.angle() + PI * 0.5
		sc = lerpf(0.68, 1.0, air_u * air_u * (3.0 - 2.0 * air_u))
	else:
		var dT := _bez3d(p0, p1, p2, p3, 1.0)
		rot = dT.angle() + PI * 0.5
		var end_rot := (endp - p3).angle() + PI * 0.5
		var kk := _ease_out((tau - touch) / (stop - touch))
		pos = p3.lerp(endp, kk)
		rot = lerpf(rot, end_rot, kk)
		sc = 1.0
		persist = _cl(1.0 - (tau - stop) / 0.35)
	var alpha := _cl(tau / 0.2) * persist
	return {"pos": pos, "rot": rot, "width": 232.0 * k * sc, "alpha": alpha,
		"active": tau >= 0.0 and tau < stop + 0.35, "key": "ju52", "mode": "plane"}


func _air_self_fly_at(C: Vector2, tau: float, k: float, fk: String) -> Dictionary:
	var g: Dictionary
	var new_cfg := _fj_cfg(fk)
	if not new_cfg.is_empty():
		g = _fj_air_geom(fk, C, tau, k)
	elif fk == "he111":
		g = _air_level_at(C, tau, k, false)
	elif fk == "ju88":
		g = _air_level_at(C, tau, k, true)
	else:
		g = _air_stuka_at(C, tau, k)
	var brk_at := 2.2 if fk == "stuka" else 2.6
	var drift := Vector2(-360, -240) * k if fk == "stuka" else Vector2(0, -280) * k
	if not new_cfg.is_empty():
		brk_at = float(new_cfg["pass"]) * 0.42
		drift = Vector2(340, -250) * k if fk == "fokker_dxxi" else Vector2(90, -300) * k
	var brk := _cl((tau - brk_at) / 1.9)
	var pos: Vector2 = g["pos"] + drift * brk * brk
	var rot: float = float(g["rot"]) + (0.22 if fk == "stuka" else (-0.28 if fk == "fokker_dxxi" else -0.10)) * brk
	var alpha := _cl(1.0 - _cl((tau - brk_at - 0.55) / 1.55)) * _cl(tau / 0.2)
	return {"pos": pos, "rot": rot, "width": float(g["width"]), "alpha": alpha,
		"active": tau >= 0.0 and alpha > 0.01, "key": str(g["key"]), "mode": "fly", "break": brk}


func _aa_target_at(s: Dictionary, _hx: String, tau: float, C: Vector2, r: float, k: float) -> Dictionary:
	var link := str(s.get("link_kind", ""))
	if link == "stuka":
		return _air_stuka_at(C, tau, k)
	if link == "ju52land":
		return _air_ju52_at(C, tau, k)
	if link == "he111" or link == "ju88" or link == "fokker_cv" or link == "fokker_cx" or link == "fokker_tv" or link == "blenheim" or link == "fokker_dxxi":
		return _fj_air_geom(link, C, tau, k)
	if bool(s.get("self_para", false)):
		var d: Dictionary = s.get("para_drop", {})
		var st := _para_state(d, tau, C, r)
		var land_t := float(d.get("landAt", 2.95))
		var landed := tau >= land_t
		var alpha := _cl(tau / 0.18) if tau < land_t else 1.0
		return {"pos": st["pos"], "rot": float(st["rot"]), "width": maxf(14.0, r * 1.35),
			"alpha": alpha, "active": tau >= 0.0 and tau < land_t + 0.55,
			"mode": "para", "landed": landed, "sx": float(st["sx"])}
	if bool(s.get("self_fly", false)):
		return _air_self_fly_at(C, tau, k, str(s.get("fly_kind", "stuka")))
	var slot: Vector3 = s.get("slot", Vector3(0.0, 0.0, 0.95))
	var T := C + Vector2(slot.x, slot.y) * r
	return {"pos": T, "rot": 0.0, "width": maxf(14.0, slot.z * r), "alpha": 1.0, "active": true, "mode": "marker"}


func _draw_aa(s: Dictionary, t: float, tier: int) -> void:
	var hx := str(s.get("hx", ""))
	if not board.state.hexes.has(hx):
		return
	var C := _hc(hx)
	var r: float = _r()
	var k := r / 51.5
	var spec := _aa_spec(tier)
	if spec.is_empty():
		return
	var ships: Array = s.get("ship_hexes", [])
	var guns: Array = s.get("gun_hexes", [])
	var is_ship_aa := str(s["kind"]) == "shipaa"
	var ship_pos: Array = []
	var gun_pos: Array = []
	for shx in ships:
		if board.state.hexes.has(str(shx)):
			ship_pos.append(_hc(str(shx)))
	for ghx in guns:
		if board.state.hexes.has(str(ghx)):
			gun_pos.append(_hc(str(ghx)))
	var origin_pos: Array = []
	if is_ship_aa:
		origin_pos = ship_pos if not ship_pos.is_empty() else gun_pos
	else:
		origin_pos = gun_pos if not gun_pos.is_empty() else ship_pos
	if origin_pos.is_empty():
		origin_pos.append(C)
	var target_kind := str(s.get("target_kind", "para"))
	var target_img := str(s.get("target_image", ""))
	var ttex := _path_tex(target_img)
	var survives := bool(s.get("target_survives", true))
	var uid_target := str(s.get("target_uid", ""))
	var self_para := bool(s.get("self_para", false))
	var self_fly := bool(s.get("self_fly", false))
	var para_owner := bool(s.get("para_owner", false))
	var fly_owner := bool(s.get("fly_owner", false))
	var t0 := _aa_target_at(s, hx, 0.0, C, r, k)
	var T: Vector2 = t0["pos"]
	var tw: float = maxf(14.0, float(t0["width"]))
	var t_hit_scale := 1.0 if target_kind == "air" else 0.72
	# 逐发生成（确定性）。偏移存成相对目标的向量，弹着点按命中时刻的目标实时位置计算。
	var rng := RandomNumberGenerator.new()
	rng.seed = 9100 + tier * 311 + int(s.get("id", 0)) % 97
	var shot_times: Array = []
	if spec.has("fire"):
		shot_times = spec["fire"].duplicate()
	else:
		for b in spec["burst"]:
			for j in int(spec["per"]):
				shot_times.append(float(b) + float(j) * float(spec["gap"]))
	var shots: Array = []
	var spread: float = float(spec["spread"])
	for i in shot_times.size():
		var at: float = float(shot_times[i])
		var hit := (tier == 1 and (i == 5 or i == 13 or i == 22 or i == 29)) or (tier == 2 and (i == 6 or i == 15 or i == 24 or i == 31))
		var ox: float = (rng.randf() - 0.5) * spread * 1.55 * k
		var oy: float = (rng.randf() - 0.5) * spread * 1.15 * k
		if hit:
			ox = (rng.randf() - 0.5) * tw * 0.28
			oy = (rng.randf() - 0.5) * tw * 0.22
		shots.append({"i": i, "at": at, "ox": ox, "oy": oy, "seed": 500 + tier * 100 + i * 7, "hit": hit})
	# 目标受击抖动（弹着越近、口径越大抖得越明显）
	var jx := 0.0
	var jy := 0.0
	var jr := 0.0
	for i in shot_times.size():
		var at2: float = float(shot_times[i])
		var a := t - (at2 + float(spec["flight"]))
		if a >= 0.0 and a < 1.3:
			var sh_i: Dictionary = shots[i]
			var dist := Vector2(float(sh_i["ox"]), float(sh_i["oy"])).length()
			var kk := exp(-a * 3.4) * exp(-dist / (150.0 * k)) * (1.3 if tier >= 3 else (1.0 if tier == 2 else 0.45)) * t_hit_scale
			jx += sin(a * 46.0 + float(sh_i["seed"])) * 7.0 * kk
			jy += cos(a * 39.0 + float(sh_i["seed"])) * 5.0 * kk
			jr += sin(a * 42.0 + float(sh_i["seed"])) * 0.12 * kk
	# 目标格与开火格高亮
	var ring_col := Color(1.0, 0.72, 0.32, 0.9)
	var ring_fill := Color(1.0, 0.62, 0.28)
	if tier == 1:
		ring_col = Color(0.81, 0.88, 0.48, 0.9)
		ring_fill = Color(0.78, 0.88, 0.47)
	elif tier == 2:
		ring_col = Color(1.0, 0.75, 0.31, 0.92)
		ring_fill = Color(1.0, 0.71, 0.27)
	_hex_mark(C, t, Color(1.0, 0.5, 0.3, 0.45), r * 0.96, Color(1.0, 0.5, 0.25), 0.05, 1.8)
	for op in origin_pos:
		_hex_mark(op, t, ring_col, r * 0.98, ring_fill, 0.09, 2.6)
	if is_ship_aa:
		for spi in ship_pos.size():
			var sp: Vector2 = ship_pos[spi]
			var bob := Vector2(0, sin(t * 2.1 + float(spi) * 1.7) * 1.3 * k)
			var cyc := fmod(t * 0.42 + float(spi) * 0.31, 1.0)
			_ring_at(sp + bob + Vector2(0, r * 0.30), r * (0.72 + 0.26 * cyc), Color(0.86, 0.95, 0.98, 0.34 * (1.0 - cyc)), 1.6 * k, 0.40)
			_ring_at(sp + bob + Vector2(0, r * 0.24), r * (0.58 + 0.06 * sin(t * 2.6 + float(spi))), Color(0.9, 0.97, 0.99, 0.42), 1.4 * k, 0.42)
	# 被射击目标本体
	var tinfo := _aa_target_at(s, hx, t, C, r, k)
	var tpos: Vector2 = tinfo["pos"]
	var tmode := str(tinfo.get("mode", "marker"))
	if self_para and para_owner:
		var pd: Dictionary = s.get("para_drop", {})
		if not pd.is_empty():
			var land_t := float(pd.get("landAt", 2.95))
			if survives or t < land_t + 0.05:
				var psc := {"hx": hx, "uid": uid_target, "seed": int(s.get("para_seed", 1)),
					"drops": [pd]}
				_draw_para(psc, t)
	if self_fly and fly_owner and bool(tinfo.get("active", false)):
		var falpha := float(tinfo.get("alpha", 1.0))
		if falpha > 0.02:
			_aircraft(str(tinfo.get("key", "ju87")), tpos + Vector2(jx, jy) * k,
				float(tinfo.get("rot", 0.0)) + sin(t * 2.3) * 0.04,
				float(tinfo.get("width", 170.0 * k)), falpha, true, sin(t * 2.4) * 0.04)
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
			# 被击退脱离时拉出烟迹
			if float(tinfo.get("break", 0.0)) > 0.08:
				for si in 4:
					var back := Vector2.from_angle(float(tinfo.get("rot", 0.0)) + PI * 0.5) * (36.0 + float(si) * 26.0) * k
					_smoke(tpos + back, (8.0 + float(si) * 3.0) * k, 0.22 * float(tinfo["break"]), Color(0.42, 0.40, 0.38))
	if tmode == "marker":
		var hover := Vector2(sin(t * 2.1 + 0.4) * 3.0, sin(t * 3.4) * 2.0) * k
		if target_kind != "air":
			hover = Vector2(sin(t * 1.7 + 0.3) * 1.5, -absf(sin(t * 2.2)) * 1.4) * k
		var roll := (sin(t * 2.3) * 0.03 if target_kind == "air" else 0.0) + jr
		tpos = T + hover + Vector2(jx, jy) * k
		if ttex != null:
			var th: float = tw * float(ttex.get_height()) / float(maxi(1, ttex.get_width()))
			var trect := Rect2(tpos - Vector2(tw, th) * 0.5, Vector2(tw, th))
			draw_rect(trect.grow(maxf(1.6, 2.0 * k)), Color(0.04, 0.035, 0.03, 0.84), true)
			draw_set_transform(tpos, roll, Vector2.ONE)
			draw_texture_rect(ttex, Rect2(-tw * 0.5, -th * 0.5, tw, th), false, Color(1, 1, 1, 1))
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
			var bcol := Color(1.0, 0.82, 0.30, 0.95) if target_kind == "air" else Color(0.86, 0.92, 1.0, 0.92)
			draw_rect(trect.grow(maxf(1.0, r * 0.035)), bcol, false, maxf(1.2, r * 0.04))
		else:
			_ring_at(tpos, tw * 0.55, Color(1.0, 0.6, 0.32, 0.85), 2.2 * k, 0.35)
			_ring_at(tpos, tw * 0.28, Color(1.0, 0.75, 0.45, 0.75), 1.7 * k, 0.45)
	# 瞄准环（脉冲）：始终套在当前正在画的目标上（飞机 / 伞兵 / 标记）
	if bool(tinfo.get("active", true)):
		var pulse := 0.5 + 0.5 * sin(t * 6.4)
		var aim_radius := tw * (0.56 + 0.08 * pulse)
		if tmode == "marker":
			aim_radius = tw * (0.62 + 0.08 * pulse)
		_ring_at(tpos, aim_radius, Color(ring_col.r, ring_col.g, ring_col.b, 0.32 + 0.25 * pulse), 1.7 * k, 0.38)
	# 逐发：出膛 -> 曳光/弹道 -> 目标附近爆炸
	for s_i in shots.size():
		var shot: Dictionary = shots[s_i]
		var age2 := t - float(shot["at"])
		if age2 < 0.0:
			continue
		var f_dur := 0.055 if tier == 1 else (0.075 if tier == 2 else 0.19)
		var gp: Vector2 = origin_pos[s_i % origin_pos.size()]
		var impact_t := float(shot["at"]) + float(spec["flight"])
		var itgt := _aa_target_at(s, hx, impact_t, C, r, k)
		var target_pt: Vector2 = itgt["pos"] + Vector2(float(shot["ox"]), float(shot["oy"]))
		var s_aim := (target_pt - gp).angle()
		var muzzle_len := 30.0 if not is_ship_aa else 20.0
		var s_muzzle := gp + Vector2.from_angle(s_aim) * muzzle_len * k
		var m_off := (4.0 if s_i % 2 else -4.0) if tier == 1 else 0.0
		var mpos := s_muzzle + Vector2.from_angle(s_aim + PI * 0.5) * m_off * k
		var fl_size := float(spec["flash"]) * (float([0.8, 1.0][s_i % 2]) if tier == 1 else (0.82 + 0.18 * float((s_i * 7) % 3) / 2.0 if tier == 2 else 1.0))
		_muzzle(mpos, s_aim, age2, f_dur, fl_size * 0.82, int(shot["seed"]))
		var sm := 0.12 if tier == 1 else (0.2 if tier == 2 else 0.5)
		if age2 < 0.7:
			var uu := age2 / 0.7
			_smoke(mpos + Vector2.from_angle(s_aim) * (10.0 + 34.0 * uu) * k + Vector2(sin(age2 * 9.0 + float(shot["seed"])) * 4.0, -16.0 * uu) * k, (5.0 + 15.0 * uu) * sm * k, (0.12 if tier == 1 else 0.27) * pow(1.0 - uu, 1.25), Color(0.69, 0.67, 0.62))
		if age2 <= float(spec["flight"]) + 0.04:
			var u := _cl(age2 / float(spec["flight"]))
			if tier <= 2:
				_tracer(mpos, target_pt, u, float(spec["tw"]) * k, spec["col"])
			else:
				_shell(mpos, target_pt, u, float(spec["tw"]) * k, spec["col"])
		if tier <= 2 and age2 < 0.32:
			var uu2 := age2 / 0.32
			var bp := gp + Vector2(6.0 + 26.0 * uu2, 4.0 - 22.0 * uu2 + 42.0 * uu2 * uu2) * k
			draw_line(bp, bp + Vector2(-3.5, -2.6) * k, Color(0.91, 0.76, 0.44, 0.85 * (1.0 - uu2)), 2.1 * k, true)
		if tier >= 3 and age2 < 0.9:
			if is_ship_aa:
				_ring_at(gp + Vector2(0, r * 0.24), r * (0.35 + 0.55 * _ease_out(age2 / 0.9)), Color(0.9, 0.97, 0.99, 0.5 * (1.0 - age2 / 0.9)), 1.8 * k, 0.42)
			else:
				_dust(gp + Vector2(14, 12) * k, age2, int(shot["seed"]), k * 0.55, 0.9, 10, 0.8)
	# 目标周围弹幕（固定在被射击目标当时的空域炸开）
	var bs: float = float(spec["burstSize"])
	if bs > 0.0:
		for i in shot_times.size():
			var shot2: Dictionary = shots[i]
			if tier == 2 and i % 2 == 0:
				continue
			var size := bs * (0.9 if tier == 2 else 1.0)
			var bt := float(shot2["at"]) + float(spec["flight"])
			var btgt := _aa_target_at(s, hx, bt, C, r, k)
			_flak_burst(Vector2(btgt["pos"]) + Vector2(float(shot2["ox"]), float(shot2["oy"])),
				t - bt, size * k, int(shot2["seed"]) + 300)
	# 防空机枪 / 小口径命中目标的火花（跟随目标当前位置）
	if tier <= 2:
		for s2 in shots:
			if not bool(s2["hit"]):
				continue
			var age3 := t - (float(s2["at"]) + float(spec["flight"]))
			if age3 < 0.0 or age3 > 0.3:
				continue
			var uu3 := age3 / 0.3
			var rr := RandomNumberGenerator.new()
			rr.seed = int(s2["seed"]) + 9
			var cur_tgt := _aa_target_at(s, hx, t, C, r, k)
			var sp: Vector2 = Vector2(cur_tgt["pos"]) + Vector2(float(s2["ox"]), float(s2["oy"]))
			for q in 7:
				var ang := rr.randf() * TAU
				var ln := (10.0 + rr.randf() * 16.0) * (0.4 + uu3) * k
				var dirp := Vector2.from_angle(ang)
				draw_line(sp + dirp * ln * 0.3, sp + dirp * ln, Color(1.0, 0.82 + 0.12 * (1.0 - uu3), 0.51, pow(1.0 - uu3, 1.3) * 0.95), 1.6 * k, true)
			_smoke(sp, (4.0 + 9.0 * uu3) * k, 0.3 * (1.0 - uu3), Color(0.47, 0.45, 0.42))


func _aa_plane_pos(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, dur: float, t: float) -> Dictionary:
	var u := _cl(t / dur)
	var p := _bez3(p0, p1, p2, p3, u)
	var d := _bez3d(p0, p1, p2, p3, u)
	var heading := d.angle()
	return {"pos": p, "heading": heading, "rot": heading + PI * 0.5, "active": t >= 0.0 and t <= dur + 0.12}


func _flak_burst(pos: Vector2, age: float, size: float, seed: int) -> void:
	if age < 0.0 or age > 1.55 or size <= 0.02:
		return
	if age < 0.22:
		var u := age / 0.22
		var al := pow(1.0 - u, 1.6)
		_glow(pos, (26.0 + 66.0 * u) * size, Color(1.0, 0.72, 0.25), al * 0.9)
	if age < 0.4:
		var u2 := age / 0.4
		_ring_at(pos, (10.0 + 52.0 * _ease_out(u2)) * size, Color(1.0, 0.93, 0.8, pow(1.0 - u2, 1.7) * 0.5), (1.2 + 2.4 * (1.0 - u2) * size) * _k(), 1.0)
	var life := minf(1.55, 1.0 + 0.40 * size / _k() if _k() > 0.0 else 1.55)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed * 131 + 7
	var n := int(round(9.0 + 10.0 * maxf(0.4, size / _k())))
	var sz_norm := maxf(0.4, size / maxf(0.05, _k()))
	if age > 0.03:
		var uu := _cl(age / life)
		var e := _ease_out(uu)
		var bx := pos.x + sin(uu * 3.1 + float(seed)) * 4.0 * size
		var by := pos.y - (8.0 + 16.0 * e) * size
		_smoke(Vector2(bx, by), (13.0 + 19.0 * e) * size, minf(1.0, age / 0.07) * pow(1.0 - uu, 1.0) * (0.50 + 0.10 * minf(1.0, sz_norm)), Color(0.165, 0.161, 0.149))
		_smoke(Vector2(bx - 5.0 * size, by - 4.0 * size), (8.0 + 12.0 * e) * size, minf(1.0, age / 0.07) * pow(1.0 - uu, 1.0) * (0.34 + 0.08 * minf(1.0, sz_norm)), Color(0.25, 0.24, 0.22))
	for i in n:
		var ang := rng.randf() * TAU
		var dist := (4.0 + rng.randf() * 12.0) * size
		var r0 := (8.0 + rng.randf() * 9.0) * size
		var ph := rng.randf() * 6.0
		var delay := rng.randf() * 0.16 * sz_norm
		var plife := life * (0.72 + 0.32 * rng.randf())
		var rise := (10.0 + rng.randf() * 18.0) * size
		var drift := (rng.randf() - 0.42) * 26.0 * size
		var dark := rng.randf()
		var tone := 34.0 + dark * 34.0
		var a := age - delay
		if a <= 0.0 or a >= plife:
			continue
		var uu2 := a / plife
		var e2 := _ease_out(uu2)
		var px := pos.x + cos(ang) * dist * (0.35 + 1.15 * e2) + drift * uu2 + sin(uu2 * 4.5 + ph) * 4.0 * size
		var py := pos.y + sin(ang) * dist * 0.86 * (0.35 + 1.15 * e2) + rise * pow(uu2, 0.75) - 9.0 * size * e2
		var rad := r0 * (0.62 + 1.05 * pow(uu2, 0.6))
		var al2 := minf(1.0, a / 0.05) * pow(1.0 - uu2, 1.05) * (0.58 + 0.30 * dark) * minf(1.0, 0.6 + sz_norm * 0.5)
		_smoke(Vector2(px, py), rad, al2, Color(tone / 255.0 + 0.03, tone / 255.0, maxf(0.02, tone / 255.0 - 0.04)))
	if age < 0.42:
		var u3 := age / 0.42
		_glow(pos, (10.0 + 22.0 * u3) * size, Color(1.0, 0.66, 0.28), pow(1.0 - u3, 1.4) * 0.9)
	if age < 0.85:
		var rs := RandomNumberGenerator.new()
		rs.seed = seed * 577 + 3
		var nf := int(round(8.0 + 10.0 * sz_norm))
		for i in nf:
			var ang2 := rs.randf() * TAU
			var sp := (70.0 + rs.randf() * 150.0) * size
			var lf := 0.32 + rs.randf() * 0.45
			var delay2 := rs.randf() * 0.04
			var a2 := age - delay2
			if a2 <= 0.0 or a2 >= lf:
				continue
			var uu3 := a2 / lf
			var d1 := sp * a2
			var d0 := sp * maxf(0.0, a2 - 0.05)
			var dirp := Vector2.from_angle(ang2)
			draw_line(pos + dirp * d0, pos + dirp * d1, Color(1.0, 0.67 + 0.235 * (1.0 - uu3), 0.35, pow(1.0 - uu3, 1.2) * 0.9), (1.0 + rs.randf() * 1.4) * maxf(0.6, sz_norm), true)


# ---------------------------------------------------------------- 场景 20 FJ 舰炮齐射
func _draw_shipgun(s: Dictionary, t: float) -> void:
	var hx := str(s.get("hx", ""))
	if not board.state.hexes.has(hx):
		return
	var C := _hc(hx)
	var r: float = _r()
	var k := r / 51.5
	var from_hx := str(s.get("from_hx", ""))
	var A := _hc(from_hx) if from_hx != "" and board.state.hexes.has(from_hx) else C + Vector2(-330, 110) * k
	if A.distance_to(C) < r * 1.5:
		A = C + Vector2(-330, 110) * k
	var uid := str(s.get("uid", ""))
	var dir := (C - A).normalized()
	_hex_mark(C, t, Color(1.0, 0.52, 0.28, 0.66), r * 0.98, Color(1.0, 0.5, 0.25), 0.08, 2.2)
	# 舰体（锚定在出发格，带轻微后坐/摇晃）
	var fire_t := 0.50
	var fa := t - fire_t
	var rec := 0.0
	var shake := 0.0
	if fa >= 0.0 and fa < 0.6:
		rec = exp(-fa * 8.0) * (1.0 - exp(-fa * 40.0))
		shake = sin(fa * 38.0) * exp(-fa * 7.0)
	var ap := A - dir * 8.0 * rec * k
	var wcyc := fmod(t * 0.42, 1.0)
	_ring_at(A + Vector2(0, r * 0.30), r * (0.72 + 0.26 * wcyc), Color(0.86, 0.95, 0.98, 0.34 * (1.0 - wcyc)), 1.6 * k, 0.40)
	_ring_at(A + Vector2(0, r * 0.24), r * (0.58 + 0.06 * sin(t * 2.6)), Color(0.9, 0.97, 0.99, 0.42), 1.4 * k, 0.42)
	if uid != "":
		_counter(uid, ap, r * 1.35, shake * 0.04)
	else:
		draw_colored_polygon(PackedVector2Array([ap + Vector2(-34, 14) * k, ap + Vector2(30, 14) * k, ap + Vector2(38, 0) * k, ap + Vector2(30, -14) * k, ap + Vector2(-34, -14) * k]), Color(0.36, 0.38, 0.4))
	# 齐射炮口焰 + 烟
	for j in 4:
		var at := fire_t + float(j) * 0.03
		var a := t - at
		if a >= 0.0 and a < 0.3:
			var mp := ap + dir * r * 0.5 + Vector2.from_angle(dir.angle() + PI * 0.5) * (float(j) - 1.5) * 9.0 * k
			_muzzle(mp, dir.angle() + float(j - 2) * 0.04, a, 0.26, 1.0, int(s["seed"]) + j)
	for j in 6:
		var u := _cl((fa - float(j) * 0.04) / 1.7)
		if fa >= 0.0 and u > 0.0 and u < 1.0:
			_smoke(ap + dir * (r * 0.5 + 80.0 * u) * k + Vector2(0, -34.0 * u) * k, (14.0 + 34.0 * u) * k, 0.28 * pow(1.0 - u, 1.25), Color(0.75, 0.72, 0.64))
	# 四发舰炮弹道（落点围绕目标格）
	var shots := [
		{"at": 1.15, "flight": 1.10, "off": Vector2(-14, -8), "sc": 0.92},
		{"at": 1.70, "flight": 1.15, "off": Vector2(12, -12), "sc": 0.86},
		{"at": 2.25, "flight": 1.13, "off": Vector2(-10, 10), "sc": 0.90},
		{"at": 2.89, "flight": 1.12, "off": Vector2(16, 8), "sc": 0.88},
	]
	for i in shots.size():
		var sh: Dictionary = shots[i]
		var at2 := float(sh["at"])
		var fl := float(sh["flight"])
		var off3: Vector2 = sh["off"]
		var E := C + off3 * k
		var S := ap + dir * r * 0.55
		_scorch(E, t - (at2 + fl), 0.68)
		if t >= at2 and t <= at2 + fl + 0.03:
			var u2 := _cl((t - at2) / fl)
			var ctrl := Vector2(lerpf(S.x, E.x, 0.5), minf(S.y, E.y) - 180.0 * k)
			for j in range(1, 8):
				var uj := u2 - float(j) * 0.03
				if uj <= 0.0:
					continue
				var pk := _bez2(S, ctrl, E, uj)
				_smoke(pk, (3.2 + float(j) * 0.9) * k, 0.17 * (1.0 - float(j) / 10.0), Color(0.87, 0.84, 0.77))
			var p := _bez2(S, ctrl, E, u2)
			var pp := _bez2(S, ctrl, E, maxf(0.0, u2 - 0.03))
			_glow(p, 14.0 * k, Color(1.0, 0.74, 0.3), 0.9)
			if p.distance_to(pp) > 0.5:
				draw_line(p - Vector2.from_angle((p - pp).angle()) * 30.0 * k, p, Color(1.0, 0.83, 0.45, 0.8), 4.4 * k, true)
		_explosion(E, t - (at2 + fl), float(sh["sc"]), int(s["seed"]) + 90 + i)
	# 落水水柱（目标若在海上可额外白柱，这里统一加沿海涟漪）
	var first_hit := 2.25
	if t >= first_hit and t < first_hit + 3.0:
		var u3 := (t - first_hit) / 3.0
		_ring_at(C + Vector2(0, r * 0.2), r * (0.5 + 1.1 * _ease_out(u3)), Color(0.86, 0.93, 0.96, 0.5 * (1.0 - u3)), 2.2)


# ---------------------------------------------------------------- 单位被消灭：算子破裂
func _build_shatter(s: Dictionary) -> void:
	if s.has("pieces"):
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = int(s["seed"]) * 173 + 11
	var xs: Array[float] = [0.0, rng.randf_range(0.24, 0.36), rng.randf_range(0.60, 0.74), 1.0]
	var ys: Array[float] = [0.0, rng.randf_range(0.24, 0.36), rng.randf_range(0.60, 0.74), 1.0]
	var pieces: Array = []
	for iy in 3:
		for ix in 3:
			pieces.append({
				"x0": xs[ix], "x1": xs[ix + 1], "y0": ys[iy], "y1": ys[iy + 1],
				"ang": rng.randf() * TAU, "sp": rng.randf_range(0.75, 1.55),
				"rot0": rng.randf_range(-0.35, 0.35), "spin": rng.randf_range(-6.5, 6.5),
				"lift": rng.randf_range(0.10, 0.60), "delay": rng.randf_range(0.0, 0.05),
				"dark": rng.randf_range(0.78, 1.0),
			})
	s["pieces"] = pieces


func _draw_shatter(s: Dictionary, t: float) -> void:
	var hx := str(s.get("hx", ""))
	if not board.state.hexes.has(hx):
		return
	var C := _hc(hx)
	var r: float = _r()
	var k := r / 51.5
	var w: float = maxf(14.0, r * 1.35)
	_build_shatter(s)
	var uid := str(s.get("uid", ""))
	var tex := _unit_tex(uid)
	# 破裂瞬间闪光
	if t < 0.22:
		var fu := _cl(t / 0.22)
		_glow(C, w * (0.55 + 0.55 * fu), Color(1.0, 0.82, 0.54), (1.0 - fu) * 0.9)
		_flash_rect(C, w * (1.10 + 0.42 * fu), (1.0 - fu) * 0.72)
	# 算子裂纹（先横后竖的折线）
	if t < 0.32:
		var ca := (1.0 - t / 0.32) * 0.9
		var crack_w := maxf(1.0, 1.8 * k)
		draw_line(C + Vector2(-w * 0.46, -w * 0.18), C + Vector2(-w * 0.10, -w * 0.04), Color(1, 0.96, 0.84, ca), crack_w, true)
		draw_line(C + Vector2(-w * 0.10, -w * 0.04), C + Vector2(w * 0.08, w * 0.14), Color(1, 0.96, 0.84, ca), crack_w, true)
		draw_line(C + Vector2(w * 0.08, w * 0.14), C + Vector2(w * 0.44, w * 0.06), Color(1, 0.96, 0.84, ca), crack_w, true)
		draw_line(C + Vector2(w * 0.04, -w * 0.44), C + Vector2(-w * 0.02, -w * 0.06), Color(1, 0.96, 0.84, ca), crack_w, true)
		draw_line(C + Vector2(-w * 0.02, -w * 0.06), C + Vector2(w * 0.16, w * 0.42), Color(1, 0.96, 0.84, ca), crack_w, true)
	# 冲击环
	if t < 0.46:
		var ru := _cl(t / 0.46)
		_ring_at(C, w * (0.30 + 0.75 * _ease_out(ru)), Color(1.0, 0.88, 0.66, (1.0 - ru) * 0.75), 2.2 * k)
	# 尘土
	if t < 1.0:
		var du := _cl(t / 1.0)
		for j in 8:
			var ang := TAU * float(j) / 8.0 + 0.35
			var dp := C + Vector2(cos(ang) * w * (0.35 + 0.72 * _ease_out(du)), sin(ang) * w * 0.34 * (0.35 + 0.72 * _ease_out(du)) - w * 0.08 * du)
			_smoke(dp, w * (0.24 + 0.20 * du), pow(1.0 - du, 1.35) * 0.42, Color(0.69, 0.65, 0.57))
	# 算子碎片（按原贴图局部裁片飞出）
	var pieces: Array = s["pieces"]
	var tw := float(tex.get_width()) if tex != null else 1.0
	var th := float(tex.get_height()) if tex != null else 1.0
	var side := str(s.get("side", ""))
	for pc in pieces:
		var age := t - float(pc["delay"])
		if age < 0.0:
			continue
		var u := _cl(age / 1.16)
		if u >= 1.0:
			continue
		var e := _ease_out(u)
		var dir := Vector2.from_angle(float(pc["ang"]))
		var dist := w * (0.14 + (0.42 + 0.38 * float(pc["sp"])) * e)
		var pos := C + dir * dist + Vector2(0, -w * 0.46 * float(pc["lift"]) * sin(PI * minf(1.0, u * 1.06)) + w * 0.50 * u * u)
		var rot := float(pc["rot0"]) + float(pc["spin"]) * u
		var alpha := _cl(1.0 - (u - 0.56) / 0.44)
		if alpha <= 0.01:
			continue
		var sc := lerpf(1.0, 0.72, u)
		var x0 := float(pc["x0"])
		var x1 := float(pc["x1"])
		var y0 := float(pc["y0"])
		var y1 := float(pc["y1"])
		var fw := (x1 - x0) * w
		var fh := (y1 - y0) * w
		draw_set_transform(pos, rot, Vector2(sc, sc))
		if tex != null:
			var src := Rect2(x0 * tw, y0 * th, (x1 - x0) * tw, (y1 - y0) * th)
			var shade := float(pc["dark"])
			draw_texture_rect_region(tex, Rect2(-fw * 0.5, -fh * 0.5, fw, fh), src, Color(shade, shade, shade, alpha))
		else:
			var c := Color(0.48, 0.54, 0.40) if side == "allied" or side == "soviet" or side == "us" or side == "british" else Color(0.52, 0.49, 0.44)
			draw_rect(Rect2(-fw * 0.5, -fh * 0.5, fw, fh), Color(c.r, c.g, c.b, alpha), true)
			draw_rect(Rect2(-fw * 0.5, -fh * 0.5, fw, fh), Color(0.12, 0.11, 0.09, alpha * 0.85), false, maxf(0.8, 1.1 * k))
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# 细碎残片
	if t < 0.95:
		var rng := RandomNumberGenerator.new()
		rng.seed = int(s["seed"]) * 97 + 5
		for j in 14:
			var ang2 := rng.randf() * TAU
			var sp2 := rng.randf_range(0.7, 1.5)
			var life := rng.randf_range(0.45, 0.9)
			if t >= life:
				continue
			var uu := t / life
			var dpos := C + Vector2.from_angle(ang2) * w * (0.25 + sp2 * _ease_out(uu)) + Vector2(0, w * 0.55 * uu * uu - w * 0.25 * sin(PI * uu))
			var da := (1.0 - uu) * 0.9
			draw_line(dpos, dpos + Vector2.from_angle(ang2 + float(j) * 1.7) * w * 0.10 * (1.0 - uu * 0.4), Color(0.16, 0.15, 0.12, da), maxf(0.8, 1.2 * k), true)


# === END ===