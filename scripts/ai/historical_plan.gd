extends RefCounted

## 依据项目《SCS-AI-战役意图与判胜对照》。方向是作战偏好，控制和计分仍由作品裁定。
const ROAD := ["E_Top.41.20", "E_Top.55.25", "C.15.13", "C.60.5", "B.23.33", "A.49.6"]
var intent := ""
var focus := []
var groups := {}
var history := []
var _last := []


func rebuild(s: GameState, side: String, paths: Dictionary) -> void:
	var sc := str(s.scenario.get("scenarioId",""))
	var attack := side == ("allied" if s.profile.work_id == "it-never-snows" else "axis")
	var ids := []
	focus = []
	groups = {}
	intent = ""
	match s.profile.work_id:
		"rostov-41":
			var mius := sc == "2.2"
			if mius:
				intent = "突破米乌斯河防线，向塔甘罗格推进" if attack else "依托米乌斯河阻击，掩护塔甘罗格"
				ids = ["loc:Taganrog", "loc:Kuybyschevo", "loc:Uspenskaya"]
			else:
				intent = "争夺罗斯托夫，控制顿河渡口" if attack else "守住或反夺罗斯托夫，向塔甘罗格反击"
				ids = ["loc:Rostov"]
				if not attack and not paths.get("loc:Rostov",{}).get("held",true) and sc == "2.4":
					ids.append("loc:Taganrog")
		"autumn-for-barbarossa":
			intent = "从维捷布斯克、奥尔沙方向向斯摩棱斯克推进" if attack else "依托两河间防线保卫斯摩棱斯克"
			for id in paths:
				if id.begins_with("vp:Smolensk:") or id.begins_with("vp:Vitebsk:") or id.begins_with("vp:Orsha:"):
					ids.append(id)
		"fallschirmjaeger":
			var hague := sc == "5.2"
			if hague:
				intent = "夺取海牙外围机场后向政府所在地推进" if attack else "反夺机场，掩护政府撤离"
			else:
				intent = "夺取南线桥群，接应地面纵队" if attack else "隔断南线桥头，阻止德军会合"
			var fields := 0
			for id in paths:
				if id.begins_with("airfield:") and paths[id].get("effective",false):
					fields += 1
			# 固定海牙城区方向，避免跟踪雾中政治单位的位置。
			if hague and fields >= 2 and attack:
				focus = ["54.13","55.16"]
			for id in paths:
				if hague:
					if id.begins_with("airfield:"):
						ids.append(id)
				elif id.begins_with("bridge:") or id == "airfield:Waalhaven":
					ids.append(id)
		"it-never-snows":
			match sc:
				"5.5":
					intent = "收缩固守奥斯特贝克据点" if attack else "压缩奥斯特贝克包围圈"
					focus = ["A.47.13","A.47.14","A.47.12"]
				"5.6","5.9":
					intent = "固守安恒桥北端，等待接应" if attack else "夺回安恒桥北端，隔离桥头堡"
					ids = ["bridge_north","decisive_bridge"]
				"5.7":
					intent = "由奈梅亨向北扩张桥头堡" if attack else "封锁奈梅亨北面通路"
					ids = ["five_places"]
				"5.8","5.11":
					intent = "保障费赫尔至乌登的公路" if attack else "在费赫尔至乌登一带截断公路"
					focus = ["C.15.13","C.16.15","C.31.9"]
				"5.10":
					intent = "控制格拉夫和奈梅亨渡口，接应装甲北上" if attack else "阻滞装甲通过奈梅亨"
					focus = ROAD.slice(3)
				"5.12":
					intent = "近卫纵队突破埃因霍温，向松镇推进" if attack else "迟滞近卫纵队，封锁埃因霍温通路"
					focus = ROAD.slice(0,2)
				_:
					intent = "空降兵分区夺桥，第30军沿公路向安恒接应" if attack else "隔离安恒桥头，分段截击公路纵队"
					focus = ROAD.duplicate()
					if attack:
						for group in s.profile.ai_formations(s,side):
							for uid in group.unit_ids:
								groups[uid] = group.id
	for id in ids:
		for h in paths.get(id,{}).get("hexes",[]):
			if h not in focus:
				focus.append(h)
	focus = focus.filter(func(h):return s.hexes.has(h) and (not s.profile.has_method("in_play_area") or s.profile.in_play_area(h)))
	var held := focus.filter(func(h):return s.control_of(h) == side)
	var key := [s.turn, focus, held]
	if key != _last and intent != "":
		history.append({"type":"historical","scenario":sc,"side":side,"turn":s.turn,
			"phase":s.phase_name(),"intent":intent,"axis":focus,"controlled_hexes":held})
		_last = key


func targets(s: GameState, side: String, uid: String) -> Array:
	var points := focus
	match groups.get(uid,""):
		"1abn","polish": points = focus.filter(func(h):return h == ROAD[5])
		"82abn": points = focus.filter(func(h):return h in [ROAD[3],ROAD[4]])
		"101abn": points = focus.filter(func(h):return h in [ROAD[1],ROAD[2]])
		"xxx_corps":
			for h in focus:
				if s.control_of(h) != side:
					return [h]
			return focus.slice(-1)
	return points.filter(func(h):return s.control_of(h) != side or s.stack_count(h,side) == 0)
