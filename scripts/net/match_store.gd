class_name NetMatchStore
extends RefCounted

const Proto = preload("res://scripts/net/protocol.gd")

## 单局存档：一份初始快照 + 逐条提交的完整记录。
##
## 口径按《SCS联机方案》第 7.2 节：
##   - 每局独立目录；初始快照写一次，之后每次提交追加一条；
##   - 每条记录带 seq、长度、校验和与回执，先写临时文件再替换；
##   - 载入时从最近有效快照读连续记录，只允许截掉未完成的尾记录；
##   - 中间校验失败就隔离该局，不跳过坏记录继续判。
##
## 首版每条记录都存一份完整局面（罗斯托夫实测约 30 KB），先保证能恢复；
## 追加时不再重读整份日志，只校验尾记录，避免长局每命令线性变慢。

const FORMAT := 1
const SNAPSHOT_FILE := "checkpoint.json"
const LOG_FILE := "log.jsonl"
const LOCK_FILE := "store.lock"
# 必须短于 MatchLease.TTL_SEC（20s）：裁判租约到期时存档锁也应已过期，
# 否则重启的新裁判会在旧锁仍新鲜时被判 STORE_LOCKED，自动重启直接失败。
const LOCK_TTL_SEC := 12
## 锁文件同样用“临时文件 + rename”替换；读方在短暂空档/半份 JSON 上重试，
## 避免接管检查把一次正常续租误判成无锁，或把新裁判挡在锁外。
const READ_ATTEMPTS := 5
const READ_RETRY_MS := 10
## 追加记录时不必每次重读整份日志：本进程刚写完的最后一条记在内存里，
## 文件长度没变就直接通过；每隔这么多次仍做一次完整校验，兜住外部改动。
const FULL_CHECK_EVERY := 50

var base_dir := "user://matches"
var match_id := ""
var dir := ""
var lock_token := ""
var _last_append_seq := -1
var _last_append_bytes := -1
var _appends_since_full := 0


func setup(base_dir_path: String, id: String) -> void:
	base_dir = base_dir_path
	match_id = id
	dir = base_dir.path_join(match_id)
	_last_append_seq = -1
	_last_append_bytes = -1
	_appends_since_full = 0
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))


## 同一存档目录只允许一个裁判进程写。锁文件带 pid、随机 token 和心跳；
## 旧裁判异常退出后心跳过期，新的裁判进程才可接管。
func lock_path() -> String:
	return dir.path_join(LOCK_FILE)


func read_lock() -> Dictionary:
	var path := lock_path()
	for attempt in READ_ATTEMPTS:
		if FileAccess.file_exists(path):
			var text := FileAccess.get_file_as_string(path)
			if text != "":
				var parsed = JSON.parse_string(text)
				if parsed is Dictionary and int((parsed as Dictionary).get("format", 0)) == FORMAT:
					return parsed
		if attempt + 1 < READ_ATTEMPTS:
			OS.delay_msec(READ_RETRY_MS)
	return {}


func acquire_lock() -> Dictionary:
	var old := read_lock()
	var old_pid := int(old.get("pid", 0))
	var updated := int(old.get("updatedAt", 0))
	if old_pid > 0 and updated > 0 \
			and int(Time.get_unix_time_from_system()) - updated < LOCK_TTL_SEC:
		return {"ok": false, "code": "STORE_LOCKED",
			"error": "存档目录已被另一个裁判进程占用", "pid": old_pid}
	var token := Crypto.new().generate_random_bytes(16).hex_encode()
	var data := {"format": FORMAT, "matchId": match_id, "pid": OS.get_process_id(),
		"token": token, "updatedAt": int(Time.get_unix_time_from_system())}
	if not _write_lock(data):
		return {"ok": false, "code": "LOCK_WRITE_FAILED", "error": "存档锁无法写入"}
	lock_token = token
	return {"ok": true, "token": token, "path": lock_path()}


func touch_lock() -> bool:
	var old := read_lock()
	if lock_token == "" or str(old.get("token", "")) != lock_token:
		return false
	var data := old.duplicate(true)
	data["updatedAt"] = int(Time.get_unix_time_from_system())
	return _write_lock(data)


func release_lock() -> bool:
	if lock_token == "":
		return true
	var old := read_lock()
	if str(old.get("token", "")) != lock_token:
		return false
	var path := lock_path()
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	lock_token = ""
	return true


func _write_lock(data: Dictionary) -> bool:
	var path := lock_path()
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var tmp := path + ".tmp." + str(OS.get_process_id())
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(data, "  "))
	f.close()
	return DirAccess.rename_absolute(tmp, path) == OK


func snapshot_path() -> String:
	return dir.path_join(SNAPSHOT_FILE)


func log_path() -> String:
	return dir.path_join(LOG_FILE)


## 开局/封存时的完整快照。seq 是它对应的已提交序号。
func write_checkpoint(seq: int, snapshot: Dictionary) -> Dictionary:
	var record := {
		"format": FORMAT,
		"matchId": match_id,
		"seq": seq,
		"snapshot": snapshot,
		"digest": Proto.sha(Proto.canonical({"seq": seq, "snapshot": snapshot})),
	}
	return _write_atomic(snapshot_path(), Proto.canonical(record))


## 追加一条提交记录；失败返回 error，调用方必须停在上一份成功局面。
func append_commit(seq: int, snapshot: Dictionary, receipt: Dictionary) -> Dictionary:
	# 追加前先确认日志尾部完整；如果上次崩溃留了半行，先截到最后一个有效记录，
	# 否则新记录会写在坏尾巴之后，恢复时永远读不到。
	var ready := _prepare_log_for_append(seq)
	if not bool(ready.get("ok", false)):
		return ready
	var body := {"seq": seq, "snapshot": snapshot, "receipt": receipt}
	var record := {
		"format": FORMAT,
		"matchId": match_id,
		"seq": seq,
		"snapshot": snapshot,
		"receipt": receipt,
		"digest": Proto.sha(Proto.canonical(body)),
	}
	var text := Proto.canonical(record)
	var f := FileAccess.open(log_path(), FileAccess.READ_WRITE)
	if f == null:
		f = FileAccess.open(log_path(), FileAccess.WRITE)
	if f == null:
		return {"ok": false, "error": "无法写入对局日志"}
	# 文件位置按字节算；中文行的字符数不等于字节数，不能用 get_as_text().length()。
	var offset := f.get_length()
	f.seek(offset)
	f.store_string(text + "\n")
	f.flush()
	var written := f.get_length()
	f.close()
	# 只读回最后一条记录校验；整份日志重读会随局长线性变慢（长局每个命令数百毫秒）。
	var payload := text + "\n"
	var payload_bytes := payload.to_utf8_buffer()
	var check := FileAccess.open(log_path(), FileAccess.READ)
	if check == null:
		return {"ok": false, "error": "写入后无法读回"}
	var actual_bytes := check.get_length()
	if actual_bytes != written or payload_bytes.size() > actual_bytes:
		check.close()
		return {"ok": false, "error": "写入校验失败", "expected_length": written,
			"actual_length": actual_bytes}
	check.seek(actual_bytes - payload_bytes.size())
	var tail := check.get_buffer(payload_bytes.size()).get_string_from_utf8()
	check.close()
	if tail != payload:
		return {"ok": false, "error": "写入校验失败", "expected_length": written,
			"actual_length": actual_bytes}
	_last_append_seq = seq
	_last_append_bytes = written
	_appends_since_full += 1
	return {"ok": true, "seq": seq, "bytes": payload_bytes.size(), "offset": offset}


func _prepare_log_for_append(target_seq: int) -> Dictionary:
	# 快路径：上一条是本进程写的，且日志长度没变，说明尾部仍然完整。
	if _last_append_seq >= 0 and target_seq == _last_append_seq + 1 \
			and _last_append_bytes >= 0 and _appends_since_full < FULL_CHECK_EVERY:
		var probe := FileAccess.open(log_path(), FileAccess.READ)
		if probe != null:
			var size := probe.get_length()
			probe.close()
			if size == _last_append_bytes:
				return {"ok": true}
	# 慢路径：首次追加、外部改动或周期性完整校验。
	_appends_since_full = 0
	var loaded: Dictionary = load_latest()
	if not bool(loaded.get("ok", false)):
		return {"ok": false, "error": "存档检查点缺失"}
	if int(loaded.get("damaged", 0)) > 0:
		return {"ok": false, "error": "日志中间损坏，拒绝继续追加"}
	if int(loaded.get("truncated", 0)) > 0:
		var repaired: Dictionary = repair_log(int(loaded.get("validLines", 0)))
		if not bool(repaired.get("ok", false)):
			return repaired
		loaded = load_latest()
		if not bool(loaded.get("ok", false)):
			return {"ok": false, "error": "修复后检查点缺失"}
		if int(loaded.get("truncated", 0)) > 0:
			return {"ok": false, "error": "日志尾部修复后仍有坏记录"}
	if int(loaded.get("seq", -1)) != target_seq - 1:
		return {"ok": false, "error": "日志序号不连续",
			"seq": int(loaded.get("seq", -1)), "want": target_seq - 1}
	return {"ok": true}


## 载入最近一份可恢复局面。
## 返回 {ok, seq, snapshot, receipt, records, validLines, truncated, damaged}
##   records：检查点之后的已提交记录数
##   validLines：日志开头到最后一处有效记录的行数，修复截尾时保留
##   truncated：尾部未完成/校验失败的记录条数（允许丢）
##   damaged>0：坏记录出现在中间，调用方应隔离该局
func load_latest() -> Dictionary:
	var checkpoint := _read_checkpoint()
	var base_seq := int(checkpoint.get("seq", -1))
	var last_snap: Dictionary = checkpoint.get("snapshot", {})
	var last_receipt: Dictionary = {}
	var records := 0
	var valid_lines := 0
	var truncated := 0
	var damaged := 0
	var f := FileAccess.open(log_path(), FileAccess.READ)
	if f == null:
		return {"ok": base_seq >= 0, "seq": base_seq, "snapshot": last_snap,
			"receipt": last_receipt, "records": records, "validLines": valid_lines,
			"truncated": 0, "damaged": 0}
	var expect := base_seq + 1
	while not f.eof_reached():
		var line := f.get_line()
		if line.strip_edges() == "":
			continue
		var parsed = JSON.parse_string(line)
		if not parsed is Dictionary:
			truncated += 1
			break
		var rec: Dictionary = parsed
		var seq := int(rec.get("seq", -1))
		var snap = rec.get("snapshot", null)
		var receipt = rec.get("receipt", {})
		if not snap is Dictionary or not receipt is Dictionary:
			truncated += 1
			break
		var want := Proto.sha(Proto.canonical(
			{"seq": seq, "snapshot": snap, "receipt": receipt}))
		if str(rec.get("digest", "")) != want:
			if seq >= expect:
				truncated += 1
			else:
				damaged += 1
			break
		# 检查点之前的记录是旧代日志，保留但不重新判，也不计入新记录数。
		if seq <= base_seq:
			valid_lines += 1
			continue
		if seq < expect:
			damaged += 1
			break
		if seq > expect:
			truncated += 1
			break
		last_snap = snap
		last_receipt = receipt
		base_seq = seq
		expect = seq + 1
		records += 1
		valid_lines += 1
	f.close()
	return {"ok": base_seq >= 0, "seq": base_seq, "snapshot": last_snap,
		"receipt": last_receipt, "records": records, "validLines": valid_lines,
		"truncated": truncated, "damaged": damaged}


## 把日志截到最后一处有效记录之后，用于异常退出后的修复。
func repair_log(keep_records: int) -> Dictionary:
	var f := FileAccess.open(log_path(), FileAccess.READ)
	if f == null:
		return {"ok": true, "kept": 0}
	var lines: Array = []
	while not f.eof_reached():
		var line := f.get_line()
		if line.strip_edges() == "":
			continue
		lines.append(line)
	f.close()
	if keep_records >= lines.size():
		return {"ok": true, "kept": lines.size()}
	var kept := lines.slice(0, keep_records)
	var text := ""
	for line in kept:
		text += str(line) + "\n"
	# 截尾后长度变了，下一次追加必须重新走完整校验。
	_last_append_seq = -1
	_last_append_bytes = -1
	_appends_since_full = 0
	return _write_atomic(log_path(), text)


func _read_checkpoint() -> Dictionary:
	# checkpoint 是原子替换；主文件校验不过时退回上一代，避免半写文件把整局判废。
	var current := _read_checkpoint_file(snapshot_path())
	if not current.is_empty():
		return current
	return _read_checkpoint_file(snapshot_path() + ".prev")


func _read_checkpoint_file(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	f.close()
	if not parsed is Dictionary:
		return {}
	var rec: Dictionary = parsed
	if int(rec.get("format", 0)) != FORMAT or str(rec.get("matchId", "")) != match_id:
		return {}
	var snap = rec.get("snapshot", null)
	if not snap is Dictionary:
		return {}
	var seq := int(rec.get("seq", -1))
	if seq < 0:
		return {}
	var want := Proto.sha(Proto.canonical({"seq": seq, "snapshot": snap}))
	if str(rec.get("digest", "")) != want:
		return {}
	return {"seq": seq, "snapshot": snap}


func _write_atomic(path: String, text: String) -> Dictionary:
	var global := ProjectSettings.globalize_path(path)
	var tmp := global + ".tmp"
	var prev := global + ".prev"
	DirAccess.make_dir_recursive_absolute(global.get_base_dir())
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return {"ok": false, "error": "无法写入临时文件"}
	f.store_string(text)
	f.flush()
	f.close()
	var check := FileAccess.open(tmp, FileAccess.READ)
	if check == null:
		return {"ok": false, "error": "临时文件无法读回"}
	var back := check.get_as_text()
	check.close()
	if back != text:
		return {"ok": false, "error": "临时文件校验失败"}
	if FileAccess.file_exists(global):
		if FileAccess.file_exists(prev):
			DirAccess.remove_absolute(prev)
		if DirAccess.rename_absolute(global, prev) != OK:
			return {"ok": false, "error": "无法保留上一代"}
	if DirAccess.rename_absolute(tmp, global) != OK:
		if FileAccess.file_exists(prev):
			DirAccess.rename_absolute(prev, global)
		return {"ok": false, "error": "无法替换正式文件"}
	return {"ok": true, "bytes": text.length()}
