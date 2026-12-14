extends SceneTree

## 裁判租约：token 绑定 matchId，心跳新鲜才有效；过期后不再认旧进程。

const LeaseScript = preload("res://scripts/net/match_lease.gd")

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
	var path := "user://net_tests/match_lease.json"
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	var token := LeaseScript.new_token()
	check("写裁判租约", LeaseScript.write(path, "m_lease_test", 1234, token), true)
	var data := LeaseScript.read(path)
	check("读回对局编号", str(data.get("matchId", "")), "m_lease_test")
	check("读回裁判 pid", int(data.get("pid", 0)), 1234)
	check("新鲜租约有效", LeaseScript.valid(path, "m_lease_test", token), true)
	check("错 token 无效", LeaseScript.valid(path, "m_lease_test", "bad"), false)
	check("错对局无效", LeaseScript.valid(path, "m_other", token), false)
	data["updatedAt"] = int(Time.get_unix_time_from_system()) - 30
	LeaseScript._write(path, data)
	check("心跳过期无效", LeaseScript.valid(path, "m_lease_test", token), false)
	check("错 token 不能续租", LeaseScript.touch(path, "m_lease_test", "bad"), false)
	check("正确 token 可续租", LeaseScript.touch(path, "m_lease_test", token), true)
	check("续租后重新有效", LeaseScript.valid(path, "m_lease_test", token), true)
	check("清理租约", LeaseScript.clear(path), true)
	check("清理后读不到", LeaseScript.read(path).is_empty(), true)

	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
