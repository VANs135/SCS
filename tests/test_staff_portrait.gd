extends SceneTree

const Portrait = preload("res://scripts/ui/staff_portrait.gd")
var fails := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, ok: bool) -> void:
	print("PASS  " if ok else "FAIL  ", label)
	if not ok:
		fails += 1


func _pool_has_all(wid: String, sid: String, side: String, options: Array) -> bool:
	var seen := {}
	for seed_value in range(64):
		seen[Portrait.select_id(wid, sid, side, seed_value)] = true
	if seen.size() != options.size():
		return false
	return options.all(func(option): return seen.has(option))


func _run() -> void:
	var used := {}
	# 罗斯托夫 / 巴巴罗萨之秋：苏军固定 1941 内务部；德军在 1941 东线步兵/装甲间随机。
	for spec in [["rostov-41", ["2.1", "2.2", "2.3", "2.4"]],
			["autumn-for-barbarossa", ["5.0"]]]:
		for sid in spec[1]:
			var soviet: String = Portrait.select_id(spec[0], sid, "soviet", 1944)
			check("%s %s soviet portrait" % [spec[0], sid], soviet == "soviet_nkvd_1941")
			used[soviet] = true
			check("%s %s axis 1941 pool" % [spec[0], sid],
				_pool_has_all(spec[0], sid, "axis",
					["german_infantry_1941", "german_panzer_1941"]))
			var axis: String = Portrait.select_id(spec[0], sid, "axis", 1944)
			check("%s %s axis stable for same game" % [spec[0], sid],
				axis == Portrait.select_id(spec[0], sid, "axis", 1944))
			used[axis] = true

	# 空降猎兵：德军空降猎兵；5.1/5.2 盟军用 1940 步兵，5.3 英法增援用 1940 装甲兵。
	for sid in ["5.1", "5.2"]:
		check("fallschirmjaeger %s axis" % sid,
			Portrait.select_id("fallschirmjaeger", sid, "axis", 7) == "german_fallschirmjaeger_1940")
		check("fallschirmjaeger %s allied" % sid,
			Portrait.select_id("fallschirmjaeger", sid, "allied", 7) == "uk_infantry_1940")
		used["german_fallschirmjaeger_1940"] = true
		used["uk_infantry_1940"] = true
	check("fallschirmjaeger 5.3 axis",
		Portrait.select_id("fallschirmjaeger", "5.3", "axis", 7) == "german_fallschirmjaeger_1940")
	check("fallschirmjaeger 5.3 allied",
		Portrait.select_id("fallschirmjaeger", "5.3", "allied", 7) == "uk_tanker_1940")
	used["uk_tanker_1940"] = true

	# INS 盟军：按剧本主体编成。
	var allied_expect := {
		"5.1": "uk_tanker_1944", "5.2": "uk_tanker_1944",
		"5.3": "uk_tanker_1944", "5.4": "uk_tanker_1944",
		"5.5": "uk_airborne_1944", "5.6": "uk_airborne_1944",
		"5.9": "uk_airborne_1944",
		"5.7": "us_82nd_1944", "5.10": "us_82nd_1944",
		"5.8": "us_101st_1944", "5.11": "us_101st_1944",
		"5.12": "uk_tanker_1944",
	}
	for sid in allied_expect:
		var got: String = Portrait.select_id("it-never-snows", sid, "allied", 1944)
		check("INS %s allied portrait" % sid, got == allied_expect[sid])
		used[got] = true

	# INS 德军：1944 西线步兵/装甲；战役剧本随机，其余按当面德军编成。
	for sid in ["5.5", "5.6", "5.7", "5.9", "5.10"]:
		var got: String = Portrait.select_id("it-never-snows", sid, "german", 1944)
		check("INS %s german panzer" % sid, got == "german_panzer_1944")
		used[got] = true
	for sid in ["5.8", "5.11", "5.12"]:
		var got: String = Portrait.select_id("it-never-snows", sid, "german", 1944)
		check("INS %s german infantry" % sid, got == "german_infantry_1944")
		used[got] = true
	for sid in ["5.1", "5.2", "5.3", "5.4"]:
		check("INS %s german 1944 pool" % sid,
			_pool_has_all("it-never-snows", sid, "german",
				["german_infantry_1944", "german_panzer_1944"]))
		used[Portrait.select_id("it-never-snows", sid, "german", 1944)] = true

	# 所有 12 张全身立绘资源都在映射中被用到，且都是不同的竖幅贴图。
	var ids: Array = Portrait.portrait_ids()
	check("all 12 portraits referenced", used.size() == 12 and ids.size() == 12)
	var signature := {}
	for id in ids:
		var tex: Texture2D = Portrait.texture_for(id)
		check("portrait texture %s" % id, tex != null and ResourceLoader.exists(
			"res://assets/staff/portraits/%s.png" % id))
		if tex != null:
			signature[tex.get_rid()] = true
			check("portrait %s is full body" % id,
				tex.get_width() == 384 and tex.get_height() == 512)
		check("portrait label %s" % id, Portrait.label_for(id) != "参谋")
	check("portrait textures are distinct", signature.size() == ids.size())
	check("unknown context falls back", Portrait.select_id("", "", "", 0) == ""
		and Portrait.select_id("it-never-snows", "9.9", "allied", 0) == ""
		and Portrait.select_id("rostov-41", "2.1", "allied", 0) == "")

	var portrait = Portrait.new()
	root.add_child(portrait)
	await process_frame
	check("default portrait is advisor", portrait.portrait_id == ""
		and portrait.portrait_texture == Portrait.default_texture())
	portrait.set_portrait("us_101st_1944")
	check("set portrait switches texture", portrait.portrait_id == "us_101st_1944"
		and portrait.portrait_texture == Portrait.texture_for("us_101st_1944"))
	portrait.set_portrait("not_a_portrait")
	check("unknown portrait restores advisor", portrait.portrait_id == ""
		and portrait.portrait_texture == Portrait.default_texture())
	portrait.queue_free()
	await process_frame
	print("Staff portrait failures ", fails)
	quit(int(fails > 0))