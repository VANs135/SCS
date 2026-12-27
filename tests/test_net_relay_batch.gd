extends SceneTree

## 网页中继出站批处理回归：
## - 积压多条大 committed 时，按条数与总字符数双上限取批，避免整批超过站点 4MB 请求上限；
## - 批量 413 时原样放回队列、下次拆小重发；单条 413 丢弃并记错，不能堵死后面的消息；
## - 发送成功后清失败计数并允许下一帧立即轮询。
##
## 运行：godot --headless --path . --script tests/test_net_relay_batch.gd

const DirectHostScript = preload("res://scripts/net/direct_host.gd")
const RelayClientScript = preload("res://scripts/net/relay_client.gd")

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	# 1) 房主端取批：按顺序跨目标席合批、按字符上限拆分，保持顺序。
	var host = DirectHostScript.new()
	host._relay_outbox = [
		{"seat": "b", "text": "a".repeat(1000000)},
		{"seat": "b", "text": "b".repeat(1000000)},
		{"seat": "b", "text": "c".repeat(1000000)},
	]
	var batch: Dictionary = host._take_relay_batch()
	var batch_texts: Array = batch.get("texts", [])
	check("房主取批按字符上限只取一条", batch_texts.size(), 1)
	check("房主取批保持顺序", str(batch_texts[0]).substr(0, 1), "a")
	check("房主取批带对应目标 key", (batch.get("targets", []) as Array).size(), 1)
	host._relay_outbox = [
		{"seat": "b", "text": "s1"},
		{"seat": "b", "text": "s2"},
		{"seat": "b", "text": "s3"},
	]
	check("小消息整批取走", (host._take_relay_batch().get("texts", []) as Array).size(), 3)
	host._relay_outbox = [
		{"seat": "b", "text": "s1"},
		{"seat": "b2", "text": "s2"},
		{"seat": "a2", "text": "s3"},
	]
	var split_batch: Dictionary = host._take_relay_batch()
	var split_targets: Array = split_batch.get("targets", [])
	check("不同目标席合成一批发（不再按席串行）", (split_batch.get("texts", []) as Array).size(), 3)
	check("多目标各自带本席 key", split_targets.size(), 3)
	check("多目标 key 互不相同", split_targets[0] != split_targets[1] and split_targets[1] != split_targets[2], true)
	host._relay_outbox = [{"seat": "b", "text": "x".repeat(100000)}]
	host._relay_sending = {"texts": ["y".repeat(150000)], "items": []}
	check("积压字符统计含待发与在途", host._relay_pending_chars(), 250000)
	host._relay_sending = {}
	host._relay_outbox = []

	# 2) 413 多条：原样放回队列，下次拆小重发。
	host._relay_outbox = []
	host._relay_sending = {
		"seat": "b", "key": "keyb",
		"texts": ["a".repeat(1000000), "b".repeat(1000000)],
		"items": [{"seat": "b", "text": "a".repeat(1000000)},
			{"seat": "b", "text": "b".repeat(1000000)}],
	}
	host._relay_inflight = "send"
	host._on_relay_http_done(HTTPRequest.RESULT_SUCCESS, 413, PackedStringArray(), PackedByteArray())
	check("413 多条放回队列", host._relay_outbox.size(), 2)
	check("413 放回保持顺序", str((host._relay_outbox[0] as Dictionary).get("text", "")).substr(0, 1), "a")
	check("413 后按上限拆成单条重发", (host._take_relay_batch().get("texts", []) as Array).size(), 1)

	# 3) 413 单条：丢弃并记错，不堵死后续。
	host._relay_outbox = [{"seat": "b", "text": "tail"}]
	host._relay_sending = {
		"seat": "b", "key": "keyb", "texts": ["x".repeat(10)],
		"items": [{"seat": "b", "text": "x".repeat(10)}],
	}
	host._relay_inflight = "send"
	host._on_relay_http_done(HTTPRequest.RESULT_SUCCESS, 413, PackedStringArray(), PackedByteArray())
	check("413 单条丢弃", host._relay_sending.is_empty(), true)
	check("413 单条不堵后续", host._relay_outbox.size(), 1)
	check("413 单条记录错误", host.last_error, "中继消息过大")

	# 4) 成功：清发送批并允许立即轮询。
	host._relay_last_poll_ms = 12345
	host._relay_fails = 3
	host._relay_sending = {
		"seat": "b", "key": "keyb", "texts": ["ok"],
		"items": [{"seat": "b", "text": "ok"}],
	}
	host._relay_inflight = "send"
	host._on_relay_http_done(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), PackedByteArray())
	check("成功清空发送批", host._relay_sending.is_empty(), true)
	check("成功后允许立即轮询", host._relay_last_poll_ms, 0)
	check("成功后失败计数清零", host._relay_fails, 0)

	# 5) 客机端取批与 413 处理。
	var guest = RelayClientScript.new(null)
	guest._outbox = ["a".repeat(1000000), "b".repeat(1000000)]
	check("客机取批按字符上限只取一条", guest._take_batch().size(), 1)
	guest._outbox = ["x1", "x2"]
	check("客机小消息整批取走", guest._take_batch().size(), 2)
	guest._outbox = []
	guest._sending = ["a".repeat(1000000), "b".repeat(1000000)]
	guest._inflight = "send"
	guest._on_http_done(HTTPRequest.RESULT_SUCCESS, 413, PackedStringArray(), PackedByteArray())
	check("客机 413 多条放回", guest._outbox.size(), 2)
	check("客机 413 后拆小", guest._take_batch().size(), 1)

	print("RESULT fails=", fails)
	quit(0 if fails == 0 else 1)
