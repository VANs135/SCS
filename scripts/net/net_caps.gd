class_name NetCaps
extends RefCounted

## 联机作品能力表。
##
## FJ 和 INS 的空降不是同一套流程：
##   - FJ：先安排 Ju-52 空运/伞降，再逐单结算防空、飘散和着地损失；
##   - INS：按 DZ/LZ 或增援表直接投送，5.4 是历史落点、无空投点。
## 现在 FJ 三剧本与 INS 5.4 开放；需要 DZ/LZ 标定的 INS 剧本先挡在
## 大厅和裁判入口，等各自的命令与待选归属做完再逐条放行。不能用一个命令硬套两作。

const WORK_FJ := "fallschirmjaeger"
const WORK_INS := "it-never-snows"

const AIR_NONE := ""
const AIR_FJ_PLANNING := "fj_planning"
const AIR_INS_HISTORICAL := "ins_historical"


static func air_mode(work_id: String) -> String:
	match work_id:
		WORK_FJ:
			return AIR_FJ_PLANNING
		WORK_INS:
			return AIR_INS_HISTORICAL
	return AIR_NONE


## 返回 {ok, reason}。reason 直接给大厅/等待室显示，不写内部错误码。
static func scenario_gate(work_id: String, scenario_id: String) -> Dictionary:
	if work_id == WORK_FJ:
		if scenario_id in ["5.1", "5.2", "5.3"]:
			return {"ok": true, "reason": ""}
		return {"ok": false, "reason": "FJ 只有 5.1/5.2/5.3；%s 不是可用剧本" % scenario_id}
	if work_id == WORK_INS:
		if scenario_id == "5.4":
			return {"ok": true, "reason": ""}
		return {"ok": false,
			"reason": "INS 当前只开放 5.4 历史空投；%s 的 DZ/LZ 标定尚未接入联机" % scenario_id}
	return {"ok": true, "reason": ""}


static func work_has_open_scenario(work_id: String, scenarios: Array) -> bool:
	for raw in scenarios:
		if not raw is Dictionary:
			continue
		var s: Dictionary = raw
		if not bool(s.get("playable", false)):
			continue
		if bool(scenario_gate(work_id, str(s.get("id", ""))).get("ok", false)):
			return true
	return false