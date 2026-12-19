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
	# 1) 房主端取批：按字符上限拆分，保持顺序。
	var host = DirectHostScript.new()
	host._relay_outbox = ["a".repeat(1000000), "b".repeat(1000000), "c".repeat(1000000)]
	var batch: Array = host._take_relay_batch()
	check("房主取批按字符上限只取一条", batch.size(), 1)
	check("房主取批保持顺序", str(batch[0]).substr(0, 1), "a")
	host._relay_outbox = ["s1", "s2", "s3"]
	check("小消息整批取走", host._take_relay_batch().size(), 3)

	# 2) 413 多条：原样放回队列，下次拆小重发。
	host._relay_outbox = []
	host._relay_sending = ["a".repeat(1000000), "b".repeat(1000000)]
	host._relay_inflight = "send"
	host._on_relay_http_done(HTTPRequest.RESULT_SUCCESS, 413, PackedStringArray(), PackedByteArray())
	check("413 多条放回队列", host._relay_outbox.size(), 2)
	check("413 放回保持顺序", str(host._relay_outbox[0]).substr(0, 1), "a")
	check("413 后按上限拆成单条重发", host._take_relay_batch().size(), 1)

	# 3) 413 单条：丢弃并记错，不堵死后续。
	host._relay_outbox = ["tail"]
	host._relay_sending = ["x".repeat(10)]
	host._relay_inflight = "send"
	host._on_relay_http_done(HTTPRequest.RESULT_SUCCESS, 413, PackedStringArray(), PackedByteArray())
	check("413 单条丢弃", host._relay_sending.is_empty(), true)
	check("413 单条不堵后续", host._relay_outbox.size(), 1)
	check("413 单条记录错误", host.last_error, "中继消息过大")

	# 4) 成功：清发送批并允许立即轮询。
	host._relay_last_poll_ms = 12345
	host._relay_fails = 3
	host._relay_sending = ["ok"]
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
