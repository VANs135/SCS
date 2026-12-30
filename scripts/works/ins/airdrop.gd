extends RefCounted
##
## INS 2.1-2.4：DZ/LZ 放置、空投点、散落、滑翔机修正、黄鸭空投。
## 状态容器仍挂在 GameState（core 只存数据，不写这些专规流程）。

const HexGrid = preload("res://scripts/core/hexgrid.gd")

var g = null


func _init(state) -> void:
	g = state


## 读 `airdrop.json`。只有声明了 mode 的剧本才有 DZ/空降阶段；其余本保持原样。
func _prepare_airdrop() -> void:
	g.airdrop = {}
	g.dz_markers.clear()
	g.dz_active = false
	g.dz_side = ""
	g.dz_mode = ""
	g.dz_selected = ""
	g.dz_alt_marker = ""
	g.dz_alt_options = []
	g.drop_selected = ""
	g.drop_marker = ""
	g.airdrop_any_zone_ids = []
	g.air_done = {}
	g.released_divisions.clear()
	g.pilots_released.clear()
	g.dz_setup_hold = false
	g.dz_choice = ""
	g.air_no_points = false
	g.air_schedule.clear()
	g.air_points = {"airDrop": 0, "glider": 0}
	g.air_spent = {"airDrop": 0, "glider": 0}
	g.air_glider_pending = {}
	g.air_pilot_pending = {}
	if g.profile == null:
		return
	var path = str(g.profile.data_dir) + "airdrop.json"
	if not FileAccess.file_exists(path):
		return
	var data = g._read_json(path)
	if not data is Dictionary:
		return
	var sid = str(g.scenario.get("scenarioId", ""))
	var entry = (data.get("scenarios", {}) as Dictionary).get(sid, null)
	if not entry is Dictionary:
		return
	g.airdrop = entry
	# 2.1a 注：这些算子「must land at an Allied DZ/LZ」，不绑在本指挥部那枚标记上。
	g.airdrop_any_zone_ids = (data.get("anyAlliedZone", []) as Array).duplicate()
	var catalog: Dictionary = data.get("markers", {})
	var mdir = str(data.get("markerDir", "res://assets/markers/ins/"))
	for mid in entry.get("markers", []):
		var src = catalog.get(str(mid), null)
		if not src is Dictionary:
			continue
		var hist = str(src.get("historicalHex", ""))
		if hist != "":
			hist = g.profile.normalize_hex(hist, g.hexes)
		var alts: Array = []
		for alt in src.get("historicalAlt", []):
			var a = g.profile.normalize_hex(str(alt), g.hexes)
			if a != "" and g.hexes.has(a):
				alts.append(a)
		var img = str(src.get("image", ""))
		g.dz_markers.append({
			"id": str(mid),
			"name": str(src.get("name", "")),
			"nameZh": str(src.get("nameZh", "")),
			"kind": str(src.get("kind", "DZ")),
			"division": str(src.get("division", "")),
			"match": (src.get("match", []) as Array).duplicate(),
			"historicalHex": hist if g.hexes.has(hist) else "",
			"historicalAlt": alts,
			"image": mdir + img if img != "" else "",
			"hex": "",
		})
	g.air_no_points = not bool(entry.get("points", true))
	var mode = str(entry.get("mode", "none"))
	var zone_side := "allied" if g.profile.side_ids().has("allied") else str(g.profile.default_side())
	if mode == "historical":
		g.dz_mode = "historical"
		# 固定历史格没有 2.1b 放置流程，dz_active 在 dz_place_historical() 之后会是 false；
		# 但盘面仍要画出这些 DZ/LZ 标记，所以归属方必须保留。否则 app._refresh()
		# 的 dz_side 门控会把 5.4/5.12 的固定标记全部藏掉。
		g.dz_side = zone_side
		dz_place_historical()
		_build_air_schedule()
		g._log("DZ/LZ：本剧本不做 2.1b 放置，按历史格放 %d 个标记；无空投点，空降按增援表抵达。"
			% dz_placed_count())
	elif mode == "choice":
		g.dz_mode = "choice"
		g.dz_choice = ""
		g.dz_active = true
		g.dz_side = zone_side
		g._log("空降：%s 需选择 1) 自由初设或 2) 历史初设。" % g.side_name(g.dz_side))
	elif mode == "planned":
		g.dz_mode = "planned"
		g.dz_active = true
		g.dz_side = zone_side
		g._log("初设：2.1b 先由%s放置 DZ/LZ 标记，%d 个标记待定。" % [
			g.side_name(g.dz_side), g.dz_markers.size()])


## 5.9/5.10/5.11 二选一。free = 2.1b 自由放置；historical = 按历史格 + 免点数。
func dz_choose(kind: String) -> bool:
	if g.dz_mode != "choice" or g.dz_choice != "":
		return false
	if kind != "free" and kind != "historical":
		return false
	g.dz_choice = kind
	if kind == "historical":
		g.dz_mode = "historical"
		dz_place_historical()
		_build_air_schedule()
		g.air_no_points = true
		if g.dz_alt_marker != "":
			# 原文写「A45.05 or A39.11」：保留放置窗，等玩家点高亮格，选完自动确认。
			g.dz_active = true
			g._log("空降初设：选历史方案；%s 的 DZ 仍在两格中待选。" %
				str(g.dz_marker(g.dz_alt_marker).get("nameZh", "波兰旅")))
			return true
		g._log("空降初设：选历史方案，按历史格放 %d 个标记，无空投点。" % dz_placed_count())
		g.dz_active = false
		g.dz_selected = ""
		_resume_after_dz()
	else:
		g.dz_mode = "planned"
		g._log("空降初设：选自由方案，先放置 %d 个 DZ/LZ。" % g.dz_markers.size())
	return true


## points=false 的剧本：从增援表取「回合 + 抵达格 + 单位」。
## 表中出现的历史落点（如 5.2 的 C58.05 / C20.25）也是空投点，照原样使用。
func _build_air_schedule() -> void:
	g.air_schedule.clear()
	var first_turn = int(g.scenario.get("firstTurn", 1))
	var table = (g.scenario.get("reinforcementTable", {}) as Dictionary).get("allies", [])
	# 5.3/5.4/5.12 规则原文写「空降单位用 5.2 的」，本剧本的增援表里没有空降批次，
	# 于是从 airdrop.json 的 scheduleFrom 指定的兄弟剧本借表。
	if (table as Array).is_empty():
		var from = str(g.airdrop.get("scheduleFrom", ""))
		if from != "" and g.profile != null:
			var sib_path = str(g.profile.data_dir) + "scenario_" + from.replace(".", "_") + ".json"
			if FileAccess.file_exists(sib_path):
				var sib = g._read_json(sib_path)
				if sib is Dictionary:
					table = (sib.get("reinforcementTable", {}) as Dictionary).get("allies", [])
	var covered = {}
	# 落点格 -> 印表里最早提到它的回合：表里点名的组解析不出来时，用它决定补投回合，
	# 免得把本该后几回合才到的算子一股脑堆到剧本首回合。
	var marker_first_turn = {}
	for row in table:
		if not row is Dictionary:
			continue
		var hx = _schedule_hex(str(row.get("entry_area", "")))
		if hx == "":
			continue
		var t = int(row.get("turn", 1))
		if not marker_first_turn.has(hx) or t < int(marker_first_turn[hx]):
			marker_first_turn[hx] = t
		for group in row.get("groups", []):
			if not group is Dictionary:
				continue
			var got = 0
			for ref in group.get("unit_refs", []):
				if not ref is Dictionary:
					continue
				if str(ref.get("status", "ok")) != "ok":
					continue
				var uid = str(ref.get("ref", ""))
				if uid == "" or not g.unit_defs.has(uid) or covered.has(uid):
					continue
				# 印表把地面进场行和空降行印在同一张表里（5.10 的 C48.07、5.11 的
				# E36.17 / C31.09 是 XXX Corps 的地面入口）。地面单位走
				# table_reinforcement_batches() 的普通增援落地，这里不能排进空投批次，
				# 否则历史方案的名册会把近卫装甲师那些营当成可投放的算子。
				var mode_ref := str(g.unit_defs[uid].get("airborne_mode", ""))
				if mode_ref != "parachute" and mode_ref != "airlanding":
					continue
				covered[uid] = true
				got += 1
				# 开局之前的那一批已经落地（其单位要么在图上、要么没赶上），不再补投。
				if t < first_turn:
					continue
				g.air_schedule.append({"turn": t, "hex": hx, "uid": uid})
			# 像「4 CW Para Bde (all)」这种组，解析不出具体算子：按这一批的落点所属
			# DZ 把还没排上的算子补进来，保证每个算子只出现一次，落点/回合仍跟印表走。
			# 只对印着 (all) 的组这么做；印了具体小队名的组解析失败时不猜，留给下面的兜底。
			var is_all = (group.get("units", []) as Array).has("all") \
				or str(group.get("units_raw", "")).contains("(all)")
			if got == 0 and is_all:
				for uid2 in _airborne_at_marker(hx, covered):
					covered[uid2] = true
					if t < first_turn:
						continue
					g.air_schedule.append({"turn": t, "hex": hx, "uid": uid2})
	# 增援表没列到的空降算子（表里点名到组、但解析不出算子）：按印表里该 DZ 落点
	# 最早出现的回合抵达；表里根本没提这个落点时，才退回剧本首回合。
	for uid in g.unit_defs:
		if covered.has(uid):
			continue
		var am = str(g.unit_defs[uid].get("airborne_mode", ""))
		if am != "parachute" and am != "airlanding":
			continue
		var m = airdrop_marker_for(str(uid))
		if m.is_empty():
			continue
		var hx2 = str(m.get("hex", ""))
		if hx2 == "":
			hx2 = str(m.get("historicalHex", ""))
		if hx2 == "":
			continue
		var t2 = int(marker_first_turn.get(hx2, first_turn))
		g.air_schedule.append({"turn": t2, "hex": hx2, "uid": str(uid)})
	g.air_schedule.sort_custom(func(a, b):
		if int(a.get("turn", 1)) != int(b.get("turn", 1)):
			return int(a.get("turn", 1)) < int(b.get("turn", 1))
		return str(a.get("hex", "")) < str(b.get("hex", "")))


## 「（all）」批次展开：落到哪一格，就把该格 DZ 标记名下、还没排上的空降算子都算进去。
## 印表用的是「4 CW Para Bde (all)」这种写法，而 units.json 只到师一级编成，
## 靠 DZ 归属比靠编成名更靠得住。
func _airborne_at_marker(hx: String, covered: Dictionary) -> Array:
	var out: Array = []
	var ids: Array = []
	for m in g.dz_markers:
		var mhx = str(m.get("hex", ""))
		if mhx == "":
			mhx = str(m.get("historicalHex", ""))
		if mhx == hx:
			ids.append(str(m.get("id", "")))
	if ids.is_empty():
		return out
	for uid in g.unit_defs:
		if covered.has(uid):
			continue
		var am = str(g.unit_defs[uid].get("airborne_mode", ""))
		if am != "parachute" and am != "airlanding":
			continue
		var m = airdrop_marker_for(str(uid))
		if m.is_empty():
			continue
		if ids.has(str(m.get("id", ""))):
			out.append(str(uid))
	return out


func _schedule_hex(raw: String) -> String:
	if raw == "" or raw == "Off-Map" or raw == "Withdraw":
		return ""
	if g.profile == null:
		return ""
	var parts := raw.split(" or ")
	var first := ""
	for part in parts:
		var hx = g.profile.normalize_hex(str(part).strip_edges(), g.hexes)
		if hx == "" or not g.hexes.has(hx):
			continue
		if first == "":
			first = hx
		# 「A45.05 or A39.11」两格都可作为历史 DZ：选了哪格，批次就落哪格。
		for m in g.dz_markers:
			if str(m.get("hex", "")) == hx:
				return hx
	return first


func dz_marker(id: String) -> Dictionary:
	for m in g.dz_markers:
		if str(m.get("id", "")) == id:
			return m
	return {}


func dz_placed_count() -> int:
	var n = 0
	for m in g.dz_markers:
		if str(m.get("hex", "")) != "":
			n += 1
	return n


func dz_ready() -> bool:
	if g.dz_markers.is_empty():
		return false
	for m in g.dz_markers:
		if str(m.get("hex", "")) == "":
			return false
	return true


func dz_select(id: String) -> bool:
	if not g.dz_active:
		return false
	if dz_marker(id).is_empty():
		return false
	g.dz_selected = id
	return true


## 2.1b 规则 1：同师所有 DZ 必须「at or within 20 hexes of any one common hex」——
## 存在一个共同格，各标记到它的距离都 ≤ 20。这个格不必是某个 DZ 格本身
## （原文只要求记下 DZ 的格号），所以按首格 20 步内的全部图内格穷举，
## 命中就返回该格，扫完没有才判违规。两点相距 21–40 格仍可能合法。
func dz_common_center(pts: Array) -> String:
	if pts.is_empty():
		return ""
	var first := str(pts[0])
	if not g.hexes.has(first):
		return ""
	var seen := {first: true}
	var frontier: Array = [first]
	var radius := 0
	while not frontier.is_empty():
		for c in frontier:
			var cs := str(c)
			var ok := true
			for p in pts:
				if HexGrid.distance(cs, str(p)) > 20:
					ok = false
					break
			if ok:
				return cs
		if radius >= 20:
			break
		var next: Array = []
		for c in frontier:
			for n in HexGrid.neighbors(str(c)):
				var nk := str(n)
				if nk == "" or seen.has(nk) or not g.hexes.has(nk):
					continue
				seen[nk] = true
				next.append(nk)
		frontier = next
		radius += 1
	return ""


## 2.1b 两条约束：同师标记都在任一共同格 20 格内；任意两个标记不同格、不相邻。
func dz_place(id: String, hx: String) -> Dictionary:
	if not g.dz_active:
		return {"ok": false, "reason": "当前不是 DZ 放置阶段"}
	var marker = dz_marker(id)
	if marker.is_empty():
		return {"ok": false, "reason": "未知标记"}
	if str(marker.get("hex", "")) != "":
		return {"ok": false, "reason": "该标记已放置"}
	var alt_pending := str(g.dz_alt_marker) == id
	if g.profile != null:
		hx = g.profile.normalize_hex(hx, g.hexes)
	if alt_pending and not (g.dz_alt_options as Array).has(hx):
		return {"ok": false, "reason": "该标记只能选 %s" % " / ".join(g.dz_alt_options)}
	if not g.hexes.has(hx):
		return {"ok": false, "reason": "格号不在图内"}
	var same_div: Array = [hx]
	for m in g.dz_markers:
		if str(m.get("id", "")) == id:
			continue
		var mhx = str(m.get("hex", ""))
		if mhx == "":
			continue
		if mhx == hx:
			return {"ok": false, "reason": "该格已有其它 DZ 标记"}
		if HexGrid.neighbors(mhx).has(hx):
			return {"ok": false, "reason": "DZ 标记不能相邻"}
		if str(m.get("division", "")) == str(marker.get("division", "")):
			same_div.append(mhx)
	if same_div.size() > 1 and dz_common_center(same_div) == "":
		return {"ok": false, "reason": "同师 DZ 必须都在任一共同格 20 格内"}
	marker["hex"] = hx
	g._log("DZ 放置：%s（%s）→ %s。" % [str(marker.get("nameZh", marker.get("name", ""))),
		str(marker.get("kind", "DZ")), hx])
	if alt_pending:
		g.dz_alt_marker = ""
		g.dz_alt_options = []
		if g.dz_mode == "historical":
			_build_air_schedule()
		if g.dz_mode == "historical" and g.dz_ready():
			g.dz_selected = ""
			dz_confirm()
			return {"ok": true, "hex": hx, "confirmed": true}
	return {"ok": true, "hex": hx}


## 历史初设里唯一允许改的情况：原文给玩家多选（historicalAlt）的标记，
## 例如 5.2 的「A45.05 or A39.11」。固定历史格不开放回手。
func _historical_options(marker: Dictionary) -> Array:
	var opts: Array = []
	var hx := str(marker.get("historicalHex", ""))
	if hx != "" and g.hexes.has(hx):
		opts.append(hx)
	for alt in (marker.get("historicalAlt", []) as Array):
		var a := str(alt)
		if a != "" and g.hexes.has(a) and not opts.has(a):
			opts.append(a)
	return opts


func dz_rechoosable(id: String) -> bool:
	var marker = dz_marker(id)
	if marker.is_empty():
		return false
	if g.dz_mode == "planned":
		return g.dz_active
	if g.dz_mode == "historical":
		# 只有剧本明给多选的历史标记才允许在初设结束前改选。
		return bool(g.dz_active or g.setup_active) \
			and not (marker.get("historicalAlt", []) as Array).is_empty()
	return false


## 2.1b 自由放置阶段：已放下的 DZ/LZ 可以收回，重新选格。
## 历史固定格不能改；历史上原文给多选的标记（historicalAlt）可以回到二选一窗。
func dz_unplace(id: String) -> Dictionary:
	var marker = dz_marker(id)
	if marker.is_empty():
		return {"ok": false, "reason": "未知标记"}
	var hx := str(marker.get("hex", ""))
	if hx == "":
		return {"ok": false, "reason": "该标记还没放置"}
	if g.dz_mode == "planned":
		if not g.dz_active:
			return {"ok": false, "reason": "当前不是 DZ 放置阶段"}
	elif g.dz_mode == "historical":
		if (marker.get("historicalAlt", []) as Array).is_empty():
			return {"ok": false, "reason": "历史 DZ 按剧本固定，不能改"}
		if not g.dz_active and not g.setup_active:
			return {"ok": false, "reason": "初设已结束，不能再改历史 DZ"}
	else:
		return {"ok": false, "reason": "当前 DZ 方案不能回手"}
	marker["hex"] = ""
	g.dz_selected = id
	if g.dz_mode == "historical":
		# 重新打开原文的二选一窗，让玩家在剧本给的两格之间改选。
		g.dz_active = true
		g.dz_side = "allied" if g.profile.side_ids().has("allied") else str(g.profile.default_side())
		g.dz_alt_marker = id
		g.dz_alt_options = _historical_options(marker)
		g._log("历史 DZ 改选：%s（%s）从 %s 收回，等玩家改选 %s。" % [
			str(marker.get("nameZh", marker.get("name", ""))),
			str(marker.get("kind", "DZ")), hx, " / ".join(g.dz_alt_options)])
	else:
		g._log("DZ 回手：%s（%s）从 %s 收回，重新选格。" % [
			str(marker.get("nameZh", marker.get("name", ""))),
			str(marker.get("kind", "DZ")), hx])
	return {"ok": true, "hex": hx}


func dz_place_historical() -> int:
	var n = 0
	var alt_ids = (g.airdrop.get("historicalAltChoice", []) as Array)
	var pending := ""
	var pending_opts: Array = []
	for m in g.dz_markers:
		var mid := str(m.get("id", ""))
		var opts: Array = []
		var hx := str(m.get("historicalHex", ""))
		if hx != "" and g.hexes.has(hx):
			opts.append(hx)
		for alt in (m.get("historicalAlt", []) as Array):
			var a := str(alt)
			if a != "" and g.hexes.has(a) and not opts.has(a):
				opts.append(a)
		# 5.2/5.3/5.9 原文写「A45.05 or A39.11」：不替玩家选主格，交给盘面高亮二选一。
		if g.dz_mode == "historical" and alt_ids.has(mid) and opts.size() > 1:
			if pending == "":
				pending = mid
				pending_opts = opts
			continue
		var pick := ""
		for o in opts:
			if g.hexes.has(str(o)):
				pick = str(o)
				break
		if pick == "":
			continue
		m["hex"] = pick
		n += 1
	if pending != "":
		g.dz_active = true
		g.dz_side = "allied" if g.profile.side_ids().has("allied") else str(g.profile.default_side())
		g.dz_selected = pending
		g.dz_alt_marker = pending
		g.dz_alt_options = pending_opts
		g._log("DZ 放置：%s 原文可选 %s，等玩家点高亮格。" % [
			str(g.dz_marker(pending).get("nameZh", pending)),
			" / ".join(pending_opts)])
	elif n > 0:
		g._log("DZ 放置：按历史格放置 %d 个标记。" % n)
	return n


func dz_confirm() -> bool:
	if not g.dz_active:
		return false
	if g.dz_mode == "choice":
		return false
	if not dz_ready():
		return false
	g.dz_active = false
	g.dz_selected = ""
	_resume_after_dz()
	return true


## DZ 阶段收尾：先回到被挂起的初设，再开局或跳到下一个阶段。
func _resume_after_dz() -> void:
	if g.dz_setup_hold:
		g.setup_active = true
		for s in g._setup_side_order():
			if not g._setup_groups_for_side(str(s)).is_empty():
				g.setup_side = str(s)
				break
		g._setup_select_next()
		g._log("DZ/LZ 放置完成，进入%s初设。" % g.side_name(g.setup_side))
	else:
		g._begin_turn()
		g._auto_skip_reinforcement()


func airdrop_enabled() -> bool:
	return not g.dz_markers.is_empty()


## 5.9/5.10/5.11 历史方案：原文允许 Turn 4 及以后只为弹药补给掷点。
## 只对声明了 historicalAmmoOnlyFromTurn 的历史方案生效，其它免点数剧本仍无点。
func airdrop_ammo_only_window() -> bool:
	if not g.air_no_points:
		return false
	var from_turn := int(g.airdrop.get("historicalAmmoOnlyFromTurn", -1))
	if from_turn < 0 or g.turn < from_turn:
		return false
	var rules = g.profile.get("rules") if g.profile != null else null
	if rules != null and rules.has_method("air_drop_phase_allowed"):
		return bool(rules.air_drop_phase_allowed(g.turn))
	return true


## 本回合是否真的有算子要投（免点数剧本在增援表没列到的回合就没活干）。
func airdrop_has_work() -> bool:
	if not airdrop_enabled():
		return false
	# 1.1：空降只发生在第 1 回合与 AM 回合；PM 回合没有空降阶段。
	var rules = g.profile.get("rules") if g.profile != null else null
	if rules != null and rules.has_method("air_drop_phase_allowed") \
			and not bool(rules.air_drop_phase_allowed(g.turn)):
		return false
	if not airdrop_roster().is_empty():
		return true
	# 2.1h：Pilot 待放也算有活干，窗口得留着提示玩家点格。
	if not airdrop_pilot_pending().is_empty():
		return true
	# 名册空了，但历史方案在 T4+ 仍有“仅弹药”的点数窗口。
	return airdrop_ammo_only_window()


## 2.1a: 每个团/旅一个 DZ，师滑翔/直属一个 LZ/DZ。按单位名后缀归到标记。
func airdrop_marker_for(uid: String) -> Dictionary:
	if not g.unit_defs.has(uid):
		return {}
	# 剧本点名不用、但归属师仍在场的算子（5.12 的 501 团、502 团 1 营）在这里挡掉：
	# 师属标记的 match 为空，会把这些算子一并兜进来。
	if (g.airdrop.get("excludeUnits", []) as Array).has(uid):
		return {}
	var d: Dictionary = g.unit_defs[uid]
	var div = str(d.get("division", ""))
	var name = str(d.get("name", ""))
	for m in g.dz_markers:
		if str(m.get("division", "")) != div:
			continue
		var hits: Array = m.get("match", [])
		if hits.is_empty():
			continue
		for tok in hits:
			if name.contains(str(tok)):
				return m
	for m in g.dz_markers:
		if str(m.get("division", "")) == div \
				and (m.get("match", []) as Array).is_empty():
			return m
	return {}


## 2.1a 注：「The Polish AT Co must land at an Allied DZ/LZ」——点名的算子不绑在本指挥部
## 那枚标记上，可以落在任一已放置的盟军 DZ/LZ。名单由 `airdrop.json` 的 anyAlliedZone 给。
func airdrop_any_zone(uid: String) -> bool:
	return (g.airdrop_any_zone_ids as Array).has(uid)


## 该算子可用的落区标记：普通算子只有本指挥部那一枚；点名的算子拿全部盟军标记
## （含还没放置格号的——名册要先把它列出来，能不能投由 `airdrop_can_drop` 判）。
func airdrop_zone_options(uid: String) -> Array:
	var out: Array = []
	if not airdrop_any_zone(uid):
		var one = airdrop_marker_for(uid)
		if not one.is_empty():
			out.append(one)
		return out
	for m in g.dz_markers:
		out.append(m)
	return out


## 当前该落的标记：显式指定的优先，其次玩家刚在盘面/名册点的那一枚；
## 都没有就取第一枚已放置的（免点数剧本按增援表格号对位）。
func airdrop_zone_pick(uid: String, marker_id: String = "") -> Dictionary:
	var opts := airdrop_zone_options(uid)
	if opts.is_empty():
		return {}
	var want := marker_id
	if want == "" and str(g.drop_selected) == uid:
		want = str(g.drop_marker)
	for m in opts:
		if str(m.get("id", "")) == want:
			return m
	if want == "" and g.air_no_points:
		var hx := ""
		for row in g.air_schedule:
			if str(row.get("uid", "")) == uid:
				hx = str(row.get("hex", ""))
				break
		if hx != "":
			for m in opts:
				if str(m.get("hex", "")) == hx:
					return m
	for m in opts:
		if str(m.get("hex", "")) != "":
			return m
	return opts[0]


## 这个格上有没有该算子能用的落区标记（盘面点格换落区）。
func airdrop_marker_at(uid: String, hx: String) -> Dictionary:
	for m in airdrop_zone_options(uid):
		if str(m.get("hex", "")) == hx:
			return m
	return {}


## 选定某枚算子并记住它要落的标记。
func airdrop_select_zone(uid: String, marker_id: String) -> bool:
	var m := airdrop_zone_pick(uid, marker_id)
	if m.is_empty():
		return false
	if str(m.get("id", "")) != marker_id and marker_id != "":
		return false
	var can := airdrop_can_drop(uid, str(m.get("id", "")))
	if not bool(can.get("ok", false)):
		return false
	g.drop_selected = uid
	g.drop_marker = str(m.get("id", ""))
	return true


func airdrop_roster() -> Array:
	var out: Array = []
	if not airdrop_enabled():
		return out
	if g.air_no_points:
		for row in g.air_schedule:
			var uid = str(row.get("uid", ""))
			if int(row.get("turn", 1)) > g.turn:
				continue
			if uid == "" or g.unit_state.has(uid) or g.air_done.has(uid):
				continue
			# 与排期同口径：只在排期表被外部写脏（旧存档、手工表）时兜一层，
			# 地面增援算子一律不进点名册。
			var mode_row := str((g.unit_defs.get(uid, {}) as Dictionary).get("airborne_mode", ""))
			if mode_row != "parachute" and mode_row != "airlanding":
				continue
			# 2.1h：1ABN 的 Pilot 在首次动用滑翔点的那一回合免费到场，落在滑翔 DZ/LZ
			# 或其邻格，不掷骰也不点名投放；到场由 InsProfile.on_glider_landed() 负责。
			if ((g.unit_defs.get(uid, {}) as Dictionary).get("capabilities", []) as Array) \
					.has("pilot_free_arrival"):
				continue
			var hx = str(row.get("hex", ""))
			if hx == "" or not g.hexes.has(hx):
				continue
			var m2 = airdrop_zone_pick(uid)
			var mid2 := str(m2.get("id", ""))
			# 2.1a 注：可落任一盟军 DZ/LZ 的算子按增援表格抵达，标记只是它的归属记录。
			if airdrop_any_zone(uid):
				m2 = airdrop_marker_at(uid, hx)
				mid2 = str(m2.get("id", ""))
			out.append({"uid": uid, "marker": mid2,
				"hex": hx, "turn": int(row.get("turn", 1)),
				"anyZone": airdrop_any_zone(uid)})
		return out
	for uid in g.unit_defs:
		var d: Dictionary = g.unit_defs[uid]
		var mode = str(d.get("airborne_mode", ""))
		if mode != "parachute" and mode != "airlanding":
			continue
		# 2.1h：Pilot 不花点数，随滑翔点自动到场，不进点名册。
		if (d.get("capabilities", []) as Array).has("pilot_free_arrival"):
			continue
		if g.unit_state.has(uid) or g.air_done.has(uid):
			continue
		var m = airdrop_zone_pick(str(uid))
		if m.is_empty():
			continue
		out.append({"uid": str(uid), "marker": str(m.get("id", "")),
			"hex": str(m.get("hex", "")), "anyZone": airdrop_any_zone(str(uid))})
	return out


## 名册按「抵达格」分行，同一格一排算子；UI 再按师分选项卡。
func airdrop_rows() -> Array:
	var rows: Array = []
	var index = {}
	for row in airdrop_roster():
		var hx = str(row.get("hex", ""))
		if not index.has(hx):
			var uid = str(row.get("uid", ""))
			var m := dz_marker(str(row.get("marker", "")))
			index[hx] = rows.size()
			rows.append({
				"hex": hx,
				"div": str(g.unit_defs.get(uid, {}).get("division", "")),
				"marker": str(row.get("marker", "")),
				"kind": str(m.get("kind", "DZ")),
				"zone": str(m.get("nameZh", m.get("name", ""))),
				"anyZone": bool(row.get("anyZone", false)),
				"units": [],
			})
		(rows[int(index[hx])]["units"] as Array).append(str(row.get("uid", "")))
	# 5.9/5.10/5.11 历史方案：名册已经投完时，T4+ 仍要有一条可见的
	# LZ/DZ 行让玩家把点数换成弹药；这些行没有算子，不是地图堆叠窗口。
	if airdrop_ammo_only_window():
		var seen_markers := {}
		for row in rows:
			seen_markers[str(row.get("marker", ""))] = true
		for m in g.dz_markers:
			if str(m.get("kind", "")) != "LZ/DZ":
				continue
			var mid := str(m.get("id", ""))
			if mid == "" or seen_markers.has(mid):
				continue
			var div := str(m.get("division", ""))
			if g.profile == null or not g.profile.has_method("ammo_pool_for_division") \
					or str(g.profile.ammo_pool_for_division(div)) == "":
				continue
			var hx := str(m.get("hex", ""))
			if hx == "" or not g.hexes.has(hx):
				continue
			rows.append({
				"hex": hx, "div": div, "marker": mid, "kind": "LZ/DZ",
				"units": [], "ammoOnly": true,
			})
	return rows


func airdrop_units(marker_id: String) -> Array:
	var out: Array = []
	for row in airdrop_roster():
		if str(row.get("marker", "")) == marker_id:
			out.append(str(row.get("uid", "")))
	return out


## 空投放点：有点数的剧本用放置/规划的 DZ；免点数的剧本用增援表指定的格。
func airdrop_hex_for(uid: String, marker_id: String = "") -> String:
	if g.air_no_points:
		for row in g.air_schedule:
			if str(row.get("uid", "")) == uid:
				return str(row.get("hex", ""))
		return ""
	return str(airdrop_zone_pick(uid, marker_id).get("hex", ""))


func airdrop_is_glider(uid: String) -> bool:
	return str(g.unit_defs.get(uid, {}).get("airborne_mode", "")) == "airlanding"


func airdrop_available_points(kind: String) -> int:
	return maxi(0, int(g.air_points.get(kind, 0)) - int(g.air_spent.get(kind, 0)))


## 2.1c: 一个点落一个算子；滑翔机算子只能花滑翔点。
## 免点数剧本（5.2/5.3/5.4/5.12）：单位按增援表抵达，不花点。
func airdrop_can_drop(uid: String, marker_id: String = "") -> Dictionary:
	if not airdrop_enabled():
		return {"ok": false, "reason": "该剧本没有空降规则"}
	if not g.air_glider_pending.is_empty():
		return {"ok": false, "reason": "先给滑翔机选定落点"}
	if not g.unit_defs.has(uid):
		return {"ok": false, "reason": "未知单位"}
	if g.unit_state.has(uid):
		return {"ok": false, "reason": "该单位已在图上"}
	var m = airdrop_zone_pick(uid, marker_id)
	if m.is_empty() and not g.air_no_points:
		# 2.1a 注点名的算子：盟军一枚 DZ/LZ 都还没放置时也走这句。
		return {"ok": false, "reason": "该单位没有对应 DZ"}
	var hx = airdrop_hex_for(uid, marker_id)
	if hx == "":
		return {"ok": false, "reason": "所属 DZ 尚未放置" if not g.air_no_points else "本回合该单位还不该到场"}
	# 免点数剧本按增援表格抵达：格号可能压根不是某枚标记的格，这时只认那枚标记本身。
	if g.air_no_points and airdrop_any_zone(uid):
		m = airdrop_marker_at(uid, hx)
	var glider = airdrop_is_glider(uid)
	if g.air_no_points:
		return {"ok": true, "glider": glider, "marker": str(m.get("id", "")), "hex": hx}
	var kind = "glider" if glider else "airDrop"
	if airdrop_available_points(kind) <= 0:
		return {"ok": false, "reason": "本回合%s点已用完" % ("滑翔" if glider else "空投")}
	return {"ok": true, "glider": glider, "marker": str(m.get("id", "")), "hex": hx}


func airdrop_select(uid: String) -> bool:
	var can = airdrop_can_drop(uid)
	if not bool(can.get("ok", false)):
		return false
	g.drop_selected = uid
	g.drop_marker = str(can.get("marker", ""))
	return true


## 2.1d: 先放到 DZ，再掷方向/距离/损失。返回骰点与落点，UI 负责动画。
## 滑翔机可以（不是必须）从散落格再挪一格：不给 adjust_hex 时先挂起，等玩家点格；
## 给了 adjust_hex 就一次落完（点散落格本身 = 不修正）。
func airdrop_drop(uid: String, dir_roll: int = 0, dist_roll: int = 0,
		loss_roll: int = 0, adjust_hex: String = "") -> Dictionary:
	var can = airdrop_can_drop(uid)
	if not bool(can.get("ok", false)):
		return {"ok": false, "reason": str(can.get("reason", "不能空降"))}
	var m = airdrop_zone_pick(uid, str(can.get("marker", "")))
	var dir = dir_roll if dir_roll > 0 else g.rng.randi_range(1, 6)
	var dist = dist_roll if dist_roll > 0 else g.rng.randi_range(1, 6)
	var loss = loss_roll if loss_roll > 0 else g.rng.randi_range(1, 6)
	var glider = bool(can.get("glider", false))
	var dz_hex = str(can.get("hex", ""))
	if glider and adjust_hex == "":
		var hold = _air_hold_glider(uid, dz_hex, dir, dist, loss, str(m.get("id", "")))
		if not hold.is_empty():
			return hold
	return _air_drop_finish(uid, dz_hex, dir, dist, loss, glider,
		adjust_hex, str(m.get("id", "")))


## 掷骰后先不落子：把散落格与「散落格 + 六邻格」交给 UI 高亮，等玩家选。
## 出图的散落没有修正余地（规则：散出地图边即消灭），此时照旧直接结算。
func _air_hold_glider(uid: String, dz_hex: String, dir: int, dist: int,
		loss: int, marker: String) -> Dictionary:
	var sc = airdrop_scatter_hex(dz_hex, dir, dist)
	if not bool(sc.get("ok", false)):
		return {}
	if bool(sc.get("off_map", false)):
		return {}
	var hx = str(sc.get("landing", ""))
	if hx == "":
		return {}
	var opts: Array = [hx]
	for nb in HexGrid.neighbors(hx):
		if g.hexes.has(nb):
			opts.append(nb)
	g.air_glider_pending = {
		"uid": uid, "dir": dir, "dist": dist, "loss": loss,
		"dz": dz_hex, "hex": hx, "options": opts, "marker": marker,
	}
	g.drop_selected = ""
	g._log("空降 %s：%s %d 格落到 %s，滑翔机可修正一格。" % [
		g.unit_name(uid), str(sc.get("direction", "")), int(sc.get("steps", 0)), hx])
	return {
		"ok": true, "pending": true, "glider": true, "marker": marker,
		"hex": hx, "options": opts, "dir_roll": dir, "dist_roll": dist,
		"loss_roll": loss, "steps": int(sc.get("steps", 0)),
		"direction": str(sc.get("direction", "")),
	}


## 滑翔机定落点：hx 必须是散落格或它的相邻格；点散落格表示不修正。
func airdrop_confirm_adjust(hx: String) -> Dictionary:
	if g.air_glider_pending.is_empty():
		return {"ok": false, "reason": "没有待定的滑翔机落点"}
	var opts: Array = g.air_glider_pending.get("options", [])
	if not opts.has(hx):
		return {"ok": false, "reason": "只能落在散落格或其相邻格"}
	var p = g.air_glider_pending
	g.air_glider_pending = {}
	return _air_drop_finish(str(p.get("uid", "")), str(p.get("dz", "")),
		int(p.get("dir", 1)), int(p.get("dist", 1)), int(p.get("loss", 1)),
		true, hx, str(p.get("marker", "")))


## 落子 + 扣点 + 记名册，一次落完的公共尾巴。
func _air_drop_finish(uid: String, dz_hex: String, dir: int, dist: int, loss: int,
		glider: bool, adjust_hex: String, marker: String) -> Dictionary:
	var res = g.resolve_air_drop(uid, dz_hex, dir, dist, loss, glider, "", adjust_hex)
	if not bool(res.get("ok", false)):
		return res
	if not g.air_no_points:
		var kind = "glider" if glider else "airDrop"
		g.air_spent[kind] = int(g.air_spent.get(kind, 0)) + 1
	g.air_done[uid] = true
	g.drop_selected = ""
	res["dir_roll"] = dir
	res["dist_roll"] = dist
	res["loss_roll"] = loss
	res["glider"] = glider
	res["marker"] = marker
	if adjust_hex != "":
		res["chosen"] = adjust_hex
	# 2.1h：1ABN 第一次动用滑翔点时，Pilot 免费到场（作品层决定，未实现的国家无副作用）。
	# 到场清单交给玩家逐枚点格放置，见 airdrop_pilot_pending() / airdrop_pilot_place()。
	if glider and g.profile != null:
		var extra = g.profile.on_glider_landed(g, marker)
		if not extra.is_empty():
			res["pilots"] = extra.get("pilots", [])
			res["pilot_hex"] = extra.get("hex", "")
			res["pilot_options"] = extra.get("options", [])
			res["pilot_pending"] = bool(extra.get("pending", false))
	return res


## 散落格预览（UI 用）：只算落点，不落子。
func airdrop_scatter_hex(dz_hex: String, dir_roll: int, dist_roll: int) -> Dictionary:
	if g.profile == null or not g.profile.has_method("air_drop_scatter_hex"):
		return {"ok": false}
	return g.profile.air_drop_scatter_hex(g, dz_hex, dir_roll, dist_roll)


func airdrop_pending() -> Dictionary:
	return g.air_glider_pending


## 2.1h：1ABN 的 Pilot 到场后由玩家自己放——这里给出待放清单与允许格。
func airdrop_pilot_pending() -> Dictionary:
	if g.air_pilot_pending is Dictionary:
		return g.air_pilot_pending
	return {}


## 放一枚 Pilot 到 1ABN 滑翔 DZ/LZ 或其邻格。一格一枚，放完清空待放清单。
func airdrop_pilot_place(hx: String) -> Dictionary:
	var pp: Dictionary = airdrop_pilot_pending()
	if pp.is_empty():
		return {"ok": false, "reason": "没有待放的 Pilot"}
	if not (pp.get("options", []) as Array).has(hx):
		return {"ok": false, "reason": "Pilot 只能放在 1ABN 滑翔 DZ/LZ 或其邻格"}
	if not g.hex_units_side(hx, "german").is_empty():
		return {"ok": false, "reason": "该格有敌军"}
	if g.stack_count(hx, "allied") >= g._stack_limit_at(hx, "allied"):
		return {"ok": false, "reason": "该格堆叠已满"}
	var uids: Array = pp.get("uids", [])
	# 待放清单只留未上场的枚数；这里再兜一层（存档/重复调用）跳过已消灭或已上场的。
	while not uids.is_empty() and g.unit_state.has(str(uids[0])) \
			and (bool(g.unit_state[str(uids[0])].get("eliminated", false))
				or str(g.unit_state[str(uids[0])].get("hex", "")) != ""):
		uids.pop_front()
	pp["uids"] = uids
	if uids.is_empty():
		g.air_pilot_pending = {}
		return {"ok": false, "reason": "Pilot 已全部就位"}
	var uid := str(uids[0])
	g._place_unit(uid, hx, false)
	g.air_done[uid] = true
	uids.pop_front()
	(pp.get("placed", []) as Array).append(uid)
	pp["uids"] = uids
	g.air_pilot_pending = pp if not uids.is_empty() else {}
	g._log("Pilot %s 放到 %s%s" % [g.unit_name(uid), hx,
		"" if not uids.is_empty() else "（全部就位）"])
	return {"ok": true, "uid": uid, "hex": hx, "left": uids.size(),
		"done": uids.is_empty()}


## 阶段结束/托管时的兜底：把待放 Pilot 按允许格顺序放到能放的位置，
## 六格全满或全被我方占满时算无处可放（消灭），别把阶段卡住。
func airdrop_pilot_auto() -> int:
	var placed := 0
	var guard := 0
	while not airdrop_pilot_pending().is_empty() and guard < 64:
		guard += 1
		var pp: Dictionary = airdrop_pilot_pending()
		var uids: Array = pp.get("uids", [])
		if uids.is_empty():
			g.air_pilot_pending = {}
			break
		var uid := str(uids[0])
		var ok := false
		for hx in pp.get("options", []):
			if bool(airdrop_pilot_place(str(hx)).get("ok", false)):
				placed += 1
				ok = true
				break
		if ok:
			continue
		# 六格都放不下（全被我方占满或全敌控）：无处可放，按消灭处理，别卡阶段。
		g.eliminate_unit(uid)
		uids.pop_front()
		pp["uids"] = uids
		g.air_pilot_pending = pp if not uids.is_empty() else {}
	return placed


## 2.1g：拿 1 个空投/滑翔点换 1 点炮兵弹药。距离掷 2d6 求和当格数（不是单位散落的
## 「距离骰/2」），也不掷空投损失骰。落点按「正常移动能不能走到」比远近：
## 友军更近 → 归该师的弹药池；敌军更近 → 丢；等距掷币。点数不论成败都扣。
func airdrop_ammo_point(kind: String, marker_id: String, dir_roll: int = 0,
		dist_a: int = 0, dist_b: int = 0) -> Dictionary:
	if not airdrop_enabled():
		return {"ok": false, "reason": "该剧本没有空降"}
	if g.air_no_points and not airdrop_ammo_only_window():
		return {"ok": false, "reason": "该剧本用固定空投表，没有点数"}
	if kind != "airDrop" and kind != "glider":
		return {"ok": false, "reason": "点数类型无效"}
	if g.profile == null or not g.profile.has_method("air_drop_ammo_scatter"):
		return {"ok": false, "reason": "该作不支持弹药点"}
	if g.profile.has_method("airdrop_ammo_allowed") and not bool(g.profile.airdrop_ammo_allowed()):
		return {"ok": false, "reason": "本剧本不用弹药空投"}
	var dz_hex = ""
	var dz_div = ""
	var dz_kind = ""
	for m in g.dz_markers:
		if str(m.get("id", "")) == marker_id:
			dz_hex = str(m.get("hex", ""))
			dz_div = str(m.get("division", ""))
			dz_kind = str(m.get("kind", ""))
			break
	if dz_hex == "" or not g.hexes.has(dz_hex):
		return {"ok": false, "reason": "该 DZ/LZ 还没放置"}
	# 1.8b：弹药点只补给有空投炮兵的三个空降师。波兰旅没有炮兵、没有弹药标记，
	# 它的 DZ 上不给投弹药（投出去也没有池子收）。
	if g.profile.ammo_pool_for_division(dz_div) == "":
		return {"ok": false, "reason": "%s没有炮兵，不能在这里空投弹药" % g._side_division_label(dz_div)}
	# 2.1f：弹药点只能投在本师那个滑翔 DZ/LZ 上（师直属单位用的那一个）。
	if dz_kind != "LZ/DZ":
		return {"ok": false, "reason": "弹药点只能投在本师的滑翔 DZ/LZ"}
	if airdrop_available_points(kind) <= 0:
		return {"ok": false, "reason": "本回合点数已用完"}
	var dir = dir_roll if dir_roll > 0 else g.rng.randi_range(1, 6)
	var da = dist_a if dist_a > 0 else g.rng.randi_range(1, 6)
	var db = dist_b if dist_b > 0 else g.rng.randi_range(1, 6)
	var distance = da + db
	var sc = g.profile.air_drop_ammo_scatter(g, dz_hex, dir, distance)
	if not bool(sc.get("ok", false)):
		return {"ok": false, "reason": str(sc.get("reason", "散落无效"))}
	var landing = str(sc.get("landing", dz_hex))
	# 1.13：落在 Enclosed 格的空投（单位或弹药点）一律销毁，不结算归属。
	if g.is_enclosed_hex(landing):
		return {
			"ok": true, "landing": landing, "direction": str(sc.get("direction", "")),
			"dir_roll": dir, "dist_roll": distance, "marker": marker_id,
			"lost": true, "pool": "", "reason": "落在 Enclosed 格，弹药点销毁", "total": 0,
		}
	var res = {
		"ok": true, "landing": landing, "direction": str(sc.get("direction", "")),
		"dir_roll": dir, "dist_roll": distance, "marker": marker_id,
		"lost": false, "pool": "", "reason": "", "total": 0,
	}
	var near_div = ""
	if bool(sc.get("off_map", false)):
		res["lost"] = true
		res["reason"] = "散落出图"
	else:
		var mine = _nearest_side_distance(landing, "allied")
		var foe = _nearest_side_distance(landing, "german")
		near_div = str(mine.get("division", ""))
		var to_friend = int(mine.get("dist", 999999))
		var to_enemy = int(foe.get("dist", 999999))
		if to_friend >= 999999 and to_enemy >= 999999:
			res["lost"] = true
			res["reason"] = "附近没有能走到该格的单位"
		elif to_enemy < to_friend:
			res["lost"] = true
			res["reason"] = "敌方更近"
		elif to_friend == to_enemy:
			# 规则：等距掷币决定归属。
			if g.rng.randi_range(1, 2) == 2:
				res["lost"] = true
				res["reason"] = "等距掷币判给敌方"
			else:
				res["pool"] = g.profile.ammo_pool_for_division(near_div)
		else:
			res["pool"] = g.profile.ammo_pool_for_division(near_div)
	if not bool(res["lost"]) and str(res["pool"]) == "":
		res["lost"] = true
		if near_div != "":
			res["reason"] = "最近的友军是%s，没有炮兵，弹药点作废" % g._side_division_label(near_div)
		else:
			res["reason"] = "最近友军不属任何有空投补给的师"
	if not g.air_no_points or airdrop_ammo_only_window():
		g.air_spent[kind] = int(g.air_spent.get(kind, 0)) + 1
	if not bool(res["lost"]):
		var pool = str(res["pool"])
		var cur = int(g.ammo.get(pool, 0))
		if g.ammo.has(pool) and cur < 0:
			pass  # 无限池不加数
		else:
			g.ammo[pool] = cur + 1
		res["total"] = g.ammo_points(pool)
	# 2.1h：1ABN 的滑翔点用在弹药点上，同样算「动用滑翔点」，Pilot 跟着到场（同样是待放）。
	if kind == "glider" and g.profile != null:
		var extra = g.profile.on_glider_landed(g, marker_id)
		if not extra.is_empty():
			res["pilots"] = extra.get("pilots", [])
			res["pilot_hex"] = extra.get("hex", "")
			res["pilot_options"] = extra.get("options", [])
			res["pilot_pending"] = bool(extra.get("pending", false))
	return res


func airdrop_points_text() -> String:
	if not airdrop_enabled():
		return ""
	if g.air_no_points:
		if not airdrop_ammo_only_window():
			return ""
		return "仅弹药：空投 %d/%d · 滑翔 %d/%d" % [
			airdrop_available_points("airDrop"), int(g.air_points.get("airDrop", 0)),
			airdrop_available_points("glider"), int(g.air_points.get("glider", 0))]
	return "空投 %d/%d · 滑翔 %d/%d" % [
		airdrop_available_points("airDrop"), int(g.air_points.get("airDrop", 0)),
		airdrop_available_points("glider"), int(g.air_points.get("glider", 0))]


func _begin_air_drop() -> void:
	if not airdrop_enabled():
		return
	g.drop_selected = ""
	g.air_glider_pending = {}
	if g.air_no_points:
		g.air_points = {"airDrop": 0, "glider": 0}
		g.air_spent = {"airDrop": 0, "glider": 0}
		if airdrop_ammo_only_window():
			var rules = g.profile.get("rules") if g.profile != null else null
			if rules != null:
				var die: int = g.rng.randi_range(1, 6)
				var p: Dictionary = rules.air_drop_points(g.turn, rules.is_am_turn(g.turn), die)
				g.air_points = {
					"airDrop": int(p.get("airDrop", 0)),
					"glider": int(p.get("glider", 0)),
				}
				g._log("空降：第 %d 回合历史方案仅弹药空投点 %d/%d（掷 %d）。" % [
					g.turn, int(g.air_points["airDrop"]), int(g.air_points["glider"]), die])
				return
		g._log("空降：第 %d 回合按增援表抵达 %d 个单位（无空投点）。" % [
			g.turn, airdrop_roster().size()])
		return
	var die = 0
	if g.turn >= 4:
		die = g.rng.randi_range(1, 6)
	var rules = g.profile.get("rules") if g.profile != null else null
	if rules == null:
		return
	var p: Dictionary = rules.air_drop_points(g.turn, rules.is_am_turn(g.turn), die)
	g.air_points = {"airDrop": int(p.get("airDrop", 0)), "glider": int(p.get("glider", 0))}
	g.air_spent = {"airDrop": 0, "glider": 0}
	g._log("空投点：第 %d 回合 空投 %d / 滑翔 %d%s。" % [
		g.turn, int(g.air_points["airDrop"]), int(g.air_points["glider"]),
		"" if die == 0 else "（掷 %d）" % die])


## 2.1g 用：按「正常移动能不能走到」算到某方最近单位的格数。
## 逐个候选单位跑一次逐格 BFS（用该单位自己的 step_cost），因此受该单位的地形
## 禁入、Enclosed、单位类别限制；敌占格绕开。只算格数，不算 MP 消耗。
## 返回 {dist, uid, division}；走不到给 999999。
func _nearest_side_distance(hx: String, side: String) -> Dictionary:
	var best = {"dist": 999999, "uid": "", "division": ""}
	if not g.hexes.has(hx):
		return best
	var cands: Array = []
	for uid in g.unit_state:
		if not g.is_alive(uid) or g.unit_side(uid) != side:
			continue
		var uh = str(g.unit_state[uid].get("hex", ""))
		if uh == "" or not g.hexes.has(uh):
			continue
		var d0 = int(HexGrid.distance(uh, hx))
		# 40 格是够用的上界（INS 图 62×36）：更远的单位不会影响「谁更近」，
		# 逐单位 BFS 也不至于跑满全场。
		if d0 < 40:
			cands.append([d0, str(uid)])
	cands.sort()
	for pair in cands:
		if int(pair[0]) >= int(best["dist"]):
			break
		var uid = str(pair[1])
		var dd = _unit_hex_distance(uid, hx, int(best["dist"]))
		if dd < int(best["dist"]):
			best = {"dist": dd, "uid": uid,
				"division": str(g.unit_def(uid).get("division", ""))}
	return best


## 单枚单位到目标格的格数（BFS，按该单位可走的格边）；走不到给 999999。
## cutoff 只用来剪枝：比它远的距离没人关心。
func _unit_hex_distance(uid: String, target_hx: String, cutoff: int) -> int:
	var src = str(g.unit_state.get(uid, {}).get("hex", ""))
	if src == "" or not g.hexes.has(src) or not g.hexes.has(target_hx):
		return 999999
	if src == target_hx:
		return 0
	var side = g.unit_side(uid)
	var blocked = {}
	for other in g.unit_state:
		if not g.is_alive(other) or g.unit_side(other) == side:
			continue
		var oh = str(g.unit_state[other].get("hex", ""))
		if oh != "":
			blocked[oh] = true
	var seen = {src: 0}
	var queue: Array = [src]
	while not queue.is_empty():
		var cur = str(queue.pop_front())
		var d = int(seen[cur])
		if d + 1 >= cutoff:
			continue
		for nb in g._nb_list.get(cur, []):
			if seen.has(nb) or not g.hexes.has(nb):
				continue
			if not bool(g.hexes[nb].get("on_map", true)):
				continue
			if blocked.has(nb):
				continue
			if g.is_enclosed_hex(nb) and not g.is_dukw(uid):
				continue
			if g.step_cost(uid, cur, nb) >= INF:
				continue
			seen[nb] = d + 1
			if nb == target_hx:
				return d + 1
			queue.append(nb)
	return 999999



## 2.1d/2.1e：落点结算后立即生效的落地后果（Enclosed 消灭、Polder 当回合不动）。
func resolve_air_drop(uid: String, dz_hex: String, dir_roll: int, dist_roll: int,
		loss_roll: int, is_glider: bool = false, adjust_dir: String = "",
		adjust_hex: String = "") -> Dictionary:
	if g.profile == null:
		return {"ok": false, "reason": "无空降规则"}
	var result: Dictionary = g.profile.resolve_air_drop(g, uid, dz_hex, dir_roll,
		dist_roll, loss_roll, is_glider, adjust_dir, adjust_hex)
	if bool(result.get("ok", false)):
		var landing := str(result.get("landing", ""))
		if landing != "" and not bool(result.get("destroyed", false)) and g.is_alive(uid):
			if g.is_enclosed_hex(landing):
				g.eliminate_unit(uid)
				result["destroyed"] = true
				result["reason"] = "落在 Enclosed 格，单位消灭"
				return result
			g.unit_state[uid]["air_dropped_turn"] = g.turn
			if g.profile != null and g.profile.landing_no_move({"terrains": g.terrain_names(landing)}, g.turn):
				g.unit_state[uid]["no_move_turn"] = g.turn
				result["landed_no_move"] = true
			g.unit_air_dropped.emit(uid, landing)
			g.fx_event.emit("landing", {"uid": uid, "hex": landing, "mode": ("glider" if is_glider else "para")})
	return result

