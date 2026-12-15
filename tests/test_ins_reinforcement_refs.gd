extends SceneTree

## B7 遗留隐患：增援表原先只锁「总数」（5.12 德军 46 / 盟军 74），
## 一旦解析器再出现「错一枚换一枚」（比如 3/Greve 掉了、INS-0115 混进来），
## 总数不变，测试照样绿。这里改成逐条比对 ref 名单：每个剧本每一方的
## 增援单位（turn + unitId）必须和基准清单完全一致，多一条少一条都红。
##
## 基准 `tests/data/ins_reinforcement_refs.json` 是把已按印表核对过的运行时
## 名单原样导出（`_工作文件/dump_reinf_refs.gd`）。源库若真的要改增援，
## 重导一次基准再提交，改动会在 diff 里看得见。
## 运行：godot --headless --path . --script tests/test_ins_reinforcement_refs.gd

const GameStateScript = preload("res://scripts/core/game_state.gd")
const GOLDEN_PATH := "res://tests/data/ins_reinforcement_refs.json"

var fails := 0


func check(name: String, got, want) -> void:
	if got == want:
		print("PASS  ", name)
	else:
		fails += 1
		print("FAIL  ", name, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _refs_of(gs, side: String) -> Array:
	var rows: Array = []
	for b in gs.table_reinforcement_batches():
		if str(b.get("side", "")) != side:
			continue
		for u in b.get("units", []):
			rows.append("%d:%s" % [int(b.get("turn", 1)), str(u.get("unitId", ""))])
	rows.sort()
	return rows


func _run() -> void:
	var raw = JSON.parse_string(FileAccess.get_file_as_string(GOLDEN_PATH))
	check("基准清单可读", raw is Dictionary, true)
	if not (raw is Dictionary):
		print("REINF-REFS fails=", fails)
		quit()
		return
	var golden: Dictionary = raw
	var scenario_ids: Array = golden.keys()
	scenario_ids.sort()
	for sid in scenario_ids:
		var gs = GameStateScript.new()
		if not gs.load_work("it-never-snows", str(sid), 11):
			check("%s 能载入" % sid, false, true)
			continue
		for side in ["allied", "german"]:
			var want: Array = (golden[sid] as Dictionary).get(side, [])
			var got: Array = _refs_of(gs, side)
			var same: bool = got == want
			if not same:
				var extra: Array = got.filter(func(x): return not want.has(x))
				var missing: Array = want.filter(func(x): return not got.has(x))
				print("      %s %s 多=%s 少=%s" % [sid, side, str(extra), str(missing)])
			check("%s %s 增援 ref 名单" % [sid, side], same, true)
	print("REINF-REFS fails=", fails)
	quit()
