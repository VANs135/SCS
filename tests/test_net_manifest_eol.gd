extends SceneTree

## 内容摘要的行尾口径：同一份文件在 Windows 工作树是 CRLF、经 git archive 到
## Linux 服务器是 LF，摘要必须一致，否则工程运行的两端对裁判报“作品版本不同”。
## 只归一 “CR+LF → LF”，单独的 CR 保留，二进制字节原样不动。

const Manifest = preload("res://scripts/net/content_manifest.gd")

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
	var crlf := PackedByteArray()
	crlf.append_array("a\r\nb\r\n".to_utf8_buffer())
	var lf := PackedByteArray()
	lf.append_array("a\nb\n".to_utf8_buffer())
	check("CRLF 归一为 LF", Manifest._normalize_newlines(crlf), lf)
	check("LF 保持原样（同一实例）", Manifest._normalize_newlines(lf), lf)

	var lone_cr := PackedByteArray()
	lone_cr.append_array("a\rb".to_utf8_buffer())
	check("孤立 CR 不动", Manifest._normalize_newlines(lone_cr), lone_cr)

	var empty := PackedByteArray()
	check("空字节原样", Manifest._normalize_newlines(empty), empty)

	var mixed := PackedByteArray()
	mixed.append_array("x\r\ny\rz".to_utf8_buffer())
	var want := PackedByteArray()
	want.append_array("x\ny\rz".to_utf8_buffer())
	check("混合行尾只并 CRLF", Manifest._normalize_newlines(mixed), want)

	print("%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
