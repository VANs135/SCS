extends SceneTree

## 64 位种子在 JSON 里不能按 double 往返：超过 2^53 的整数会被改写，
## 检查点摘要随之失配，裁判第一条命令就会报“存档检查点缺失”。
## 本回归锁定 seedValue 的字符串封装、检查点读回和会话恢复。

const SessionScript = preload("res://scripts/net/match_session.gd")
const StoreScript = preload("res://scripts/net/match_store.gd")

const WORK := "it-never-snows"
const SCEN := "5.4"
const BIG_SEED := -4918952815733305330

var pass_n := 0
var fail_n := 0


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var mid := "m_seed_roundtrip_%d" % Time.get_ticks_msec()
	var store = StoreScript.new()
	store.setup("user://net_seed_roundtrip", mid)
	var game := GameState.new()
	check("载入 INS 5.4", game.load_work(WORK, SCEN, BIG_SEED), true)
	var session = SessionScript.new()
	var started: Dictionary = session.setup_new(game, {"a": "german", "b": "allied"},
		store, WORK, SCEN)
	check("开局快照写入", bool(started.get("ok", false)), true)
	if not bool(started.get("ok", false)):
		quit(1)
		return

	var loaded: Dictionary = store.load_latest()
	check("检查点读回", bool(loaded.get("ok", false)), true)
	var snap: Dictionary = loaded.get("snapshot", {})
	check("种子按字符串保存", typeof(snap.get("seedValue", null)), TYPE_STRING)
	check("种子值不变", str(snap.get("seedValue", "")), str(BIG_SEED))

	# 第一条命令的持久化会先复核检查点；修复前这里必定返回“存档检查点缺失”。
	session.seq = 1
	var appended: Dictionary = store.append_commit(1, session.snapshot(), {})
	check("追加日志通过检查点复核", bool(appended.get("ok", false)), true)
	if not bool(appended.get("ok", false)):
		print("  error=", appended.get("error", ""))

	var again: Dictionary = SessionScript.resume(store, mid)
	check("会话恢复", bool(again.get("ok", false)), true)
	if bool(again.get("ok", false)):
		var s2 = again.get("session")
		check("恢复后的种子不变", str(int(s2.state.seed_value)), str(BIG_SEED))
		check("恢复后序号一致", int(s2.seq), 1)

	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)