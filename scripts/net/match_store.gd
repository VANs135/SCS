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
## 日志记录改为「相对上一条的紧凑补丁」：追加时不再写整份局面（大剧本每步可达
## 100KB+），载入时从检查点起逐条应用补丁还原最后的完整快照。旧格式（记录里带
## 完整 snapshot）继续兼容读取；追加时不再重读整份日志，只校验尾记录。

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
## 最近一条已写入记录对应的完整快照，用于计算下一条增量补丁。
var _last_snapshot: Dictionary = {}
var _last_snapshot_seq := -1
## 持久打开的日志追加句柄：每步重开文件在 Windows 上约多 8ms，
## 长局每拍落盘会被文件打开/关闭吞掉大量时间；外部改动/修复前先关闭重开。
var _log_handle: FileAccess = null


func close_log() -> void:
	if _log_handle != null:
		_log_handle.close()
		_log_handle = null


func setup(base_dir_path: String, id: String) -> void:
	close_log()
	base_dir = base_dir_path
	match_id = id
	dir = base_dir.path_join(match_id)
	_last_append_seq = -1
	_last_append_bytes = -1
	_appends_since_full = 0
	_last_snapshot = {}
	_last_snapshot_seq = -1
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
	close_log()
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
	var old_rec := _read_checkpoint_file(snapshot_path())
	var old_seq := int(old_rec.get("seq", -1))
	var record := {
		"format": FORMAT,
		"matchId": match_id,
		"seq": seq,
		"snapshot": snapshot,
		"digest": Proto.sha(Proto.canonical({"seq": seq, "snapshot": snapshot})),
	}
	var r := _write_atomic(snapshot_path(), Proto.canonical(record))
	if bool(r.get("ok", false)):
		_last_snapshot = snapshot
		_last_snapshot_seq = seq
		# 滚动保留当前检查点与上一代检查点（.prev）：只裁掉上一代检查点已覆盖的旧日志，
		# 这样 .prev + 日志仍可恢复，同时长局日志只保留最近一段，不随总步数无限增长。
		if old_seq >= 0 and old_seq <= seq:
			_trim_log_after_checkpoint(old_seq if old_seq < seq else seq, seq)
	return r


## 日志只保留 keep_after_seq 之后的记录；checkpoint_seq 用于恢复追加快路径状态。
func _trim_log_after_checkpoint(keep_after_seq: int, checkpoint_seq: int) -> void:
	close_log()
	if not FileAccess.file_exists(log_path()):
		_last_append_seq = checkpoint_seq
		_last_append_bytes = 0
		_appends_since_full = 0
		return
	var kept: Array = []
	var dropped := 0
	var last_seq := -1
	var saw_invalid := false
	var f := FileAccess.open(log_path(), FileAccess.READ)
	if f != null:
		while not f.eof_reached():
			var line := f.get_line()
			if line.strip_edges() == "":
				continue
			var parsed = JSON.parse_string(line)
			if not parsed is Dictionary:
				# 坏行原样保留，交给载入端按原口径判尾部截断/中间损坏，不在裁剪时静默吞掉。
				kept.append(line)
				saw_invalid = true
				continue
			var rec_seq := int((parsed as Dictionary).get("seq", -1))
			if rec_seq > keep_after_seq:
				kept.append(line)
				if rec_seq > last_seq:
					last_seq = rec_seq
			else:
				dropped += 1
		f.close()
	if dropped > 0:
		var text := ""
		for line in kept:
			text += str(line) + "\n"
		_write_atomic(log_path(), text)
	var size := 0
	if FileAccess.file_exists(log_path()):
		size = FileAccess.get_file_as_bytes(log_path()).size()
	if saw_invalid or last_seq > checkpoint_seq:
		_last_append_seq = -1
		_last_append_bytes = -1
	elif kept.is_empty() or last_seq <= checkpoint_seq:
		_last_append_seq = checkpoint_seq
		_last_append_bytes = size
	else:
		_last_append_seq = -1
		_last_append_bytes = -1
	_appends_since_full = 0


## 追加一条提交记录；失败返回 error，调用方必须停在上一份成功局面。
func append_commit(seq: int, snapshot: Dictionary, receipt: Dictionary) -> Dictionary:
	# 追加前先确认日志尾部完整；如果上次崩溃留了半行，先截到最后一个有效记录，
	# 否则新记录会写在坏尾巴之后，恢复时永远读不到。
	var ready := _prepare_log_for_append(seq)
	if not bool(ready.get("ok", false)):
		return ready
	if _last_snapshot_seq != seq - 1 or _last_snapshot.is_empty():
		var prev: Dictionary = load_latest()
		if bool(prev.get("ok", false)) and not ((prev.get("snapshot", {}) as Dictionary).is_empty()):
			_last_snapshot = prev.get("snapshot", {}) as Dictionary
			_last_snapshot_seq = int(prev.get("seq", -1))
	var record := {}
	var body := {}
	if _last_snapshot_seq == seq - 1 and not _last_snapshot.is_empty():
		var patch = _snapshot_diff(_last_snapshot, snapshot)
		if patch == null:
			patch = {}
		body = {"seq": seq, "patch": patch, "receipt": receipt}
		record = {
			"format": FORMAT,
			"matchId": match_id,
			"seq": seq,
			"patch": patch,
			"receipt": receipt,
			"digest": Proto.sha(Proto.canonical(body)),
		}
	else:
		# 没有可用的上一条基线时退回旧格式完整快照（载入端两种格式都认）。
		body = {"seq": seq, "snapshot": snapshot, "receipt": receipt}
		record = {
			"format": FORMAT,
			"matchId": match_id,
			"seq": seq,
			"snapshot": snapshot,
			"receipt": receipt,
			"digest": Proto.sha(Proto.canonical(body)),
		}
	var text := Proto.canonical(record)
	if _log_handle == null:
		_log_handle = FileAccess.open(log_path(), FileAccess.READ_WRITE)
		if _log_handle == null:
			# 新局日志文件还不存在：先创建空文件，再以 READ_WRITE 打开，
			# 这样写完可以直接在同一句柄上读回校验。
			var make := FileAccess.open(log_path(), FileAccess.WRITE)
			if make != null:
				make.close()
			_log_handle = FileAccess.open(log_path(), FileAccess.READ_WRITE)
		if _log_handle == null:
			return {"ok": false, "error": "无法写入对局日志"}
	var f: FileAccess = _log_handle
	# 文件位置按字节算；中文行的字符数不等于字节数，不能用 get_as_text().length()。
	var offset := f.get_length()
	f.seek(offset)
	f.store_string(text + "\n")
	f.flush()
	var written := f.get_length()
	# 只读回最后一条记录校验；整份日志重读会随局长线性变慢（长局每个命令数百毫秒）。
	var payload := text + "\n"
	var payload_bytes := payload.to_utf8_buffer()
	var actual_bytes := f.get_length()
	if actual_bytes != written or payload_bytes.size() > actual_bytes:
		close_log()
		return {"ok": false, "error": "写入校验失败", "expected_length": written,
			"actual_length": actual_bytes}
	f.seek(actual_bytes - payload_bytes.size())
	var tail := f.get_buffer(payload_bytes.size()).get_string_from_utf8()
	f.seek(actual_bytes)
	if tail != payload:
		close_log()
		return {"ok": false, "error": "写入校验失败", "expected_length": written,
			"actual_length": actual_bytes}
	_last_append_seq = seq
	_last_append_bytes = written
	_appends_since_full += 1
	_last_snapshot = snapshot
	_last_snapshot_seq = seq
	return {"ok": true, "seq": seq, "bytes": payload_bytes.size(), "offset": offset}


func _prepare_log_for_append(target_seq: int) -> Dictionary:
	# 快路径：上一条是本进程写的，且日志长度没变，说明尾部仍然完整。
	if _last_append_seq >= 0 and target_seq == _last_append_seq + 1 \
			and _last_append_bytes >= 0 and _appends_since_full < FULL_CHECK_EVERY:
		if _log_handle != null:
			if _log_handle.get_length() == _last_append_bytes:
				return {"ok": true}
		else:
			var probe := FileAccess.open(log_path(), FileAccess.READ)
			if probe != null:
				var size := probe.get_length()
				probe.close()
				if size == _last_append_bytes:
					return {"ok": true}
	# 慢路径：首次追加、外部改动或周期性完整校验。先关持久句柄，
	# 避免旧句柄位置/缓冲影响外部修复后的重开。
	_appends_since_full = 0
	close_log()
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
	if not ((loaded.get("snapshot", {}) as Dictionary).is_empty()):
		_last_snapshot = loaded.get("snapshot", {}) as Dictionary
		_last_snapshot_seq = int(loaded.get("seq", -1))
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
		var receipt = rec.get("receipt", {})
		if not receipt is Dictionary:
			truncated += 1
			break
		var has_snapshot := rec.has("snapshot")
		var has_patch := rec.has("patch") and rec.get("patch") is Dictionary
		if not has_snapshot and not has_patch:
			truncated += 1
			break
		var want := ""
		if has_patch:
			var patch = rec.get("patch", {})
			want = Proto.sha(Proto.canonical(
				{"seq": seq, "patch": patch, "receipt": receipt}))
		else:
			var snap0 = rec.get("snapshot", null)
			if not snap0 is Dictionary:
				truncated += 1
				break
			want = Proto.sha(Proto.canonical(
				{"seq": seq, "snapshot": snap0, "receipt": receipt}))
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
		if has_patch:
			var applied = _apply_patch_value(last_snap, rec.get("patch", {}))
			if not applied is Dictionary:
				truncated += 1
				break
			last_snap = applied
		else:
			last_snap = rec.get("snapshot", {}) as Dictionary
		last_receipt = receipt
		base_seq = seq
		expect = seq + 1
		records += 1
		valid_lines += 1
	f.close()
	# JSON 解析把所有数字读成 float；把整数值归一回 int，快照与追加端的内存
	# 快照一致，下一次写日志才能算出小补丁而不是整份 100KB+ 的“类型差异”。
	last_snap = _normalize_numbers(last_snap) as Dictionary
	return {"ok": base_seq >= 0, "seq": base_seq, "snapshot": last_snap,
		"receipt": last_receipt, "records": records, "validLines": valid_lines,
		"truncated": truncated, "damaged": damaged}


func _normalize_numbers(v):
	if v is float:
		var fv := float(v)
		if fv == floor(fv) and absf(fv) < 9007199254740992.0:
			return int(fv)
		return fv
	if v is Dictionary:
		var d: Dictionary = v
		for raw_key in d.keys():
			d[raw_key] = _normalize_numbers(d[raw_key])
		return d
	if v is Array:
		var a: Array = v
		for i in a.size():
			a[i] = _normalize_numbers(a[i])
		return a
	return v


## 计算 old -> new 的紧凑补丁（JSON 友好）：
## - 字典只列变化键，键被删除记 null；
## - 数组优先识别尾部追加/截断（战报行、待选队列等），其余整体替换（$list）。
## 返回 null 表示完全一致。
func _snapshot_diff(old, new):
	if old == new:
		return null
	if old is Dictionary and new is Dictionary:
		var out := {}
		for raw_key in (new as Dictionary).keys():
			var key := str(raw_key)
			if not (old as Dictionary).has(key):
				out[key] = new[raw_key]
			else:
				var sub = _snapshot_diff(old[key], new[raw_key])
				if sub != null:
					out[key] = sub
		for raw_key in (old as Dictionary).keys():
			if not (new as Dictionary).has(raw_key):
				out[str(raw_key)] = null
		if out.is_empty():
			return null
		return out
	if old is Array and new is Array:
		var a: Array = old
		var b: Array = new
		var common := mini(a.size(), b.size())
		var prefix := 0
		while prefix < common and a[prefix] == b[prefix]:
			prefix += 1
		if prefix == b.size() and prefix <= a.size():
			return {"$trunc": b.size()}
		if prefix == a.size() and b.size() > a.size():
			return {"$push": b.slice(a.size())}
		return {"$list": b}
	return new


## 应用 _snapshot_diff 生成的补丁；原地合并字典，返回应用后的值。
func _apply_patch_value(old, patch):
	if patch is Dictionary:
		var pd: Dictionary = patch
		if pd.has("$list"):
			return pd["$list"]
		if pd.has("$push"):
			var base_arr: Array = (old as Array).duplicate() if old is Array else []
			var add = pd.get("$push", [])
			if add is Array:
				base_arr.append_array(add)
			return base_arr
		if pd.has("$trunc"):
			var cut := int(pd.get("$trunc", 0))
			return (old as Array).slice(0, cut) if old is Array else []
		var target: Dictionary = old if old is Dictionary else {}
		for raw_key in pd.keys():
			var key := str(raw_key)
			var v = pd[raw_key]
			if v == null:
				target.erase(key)
			elif target.has(key):
				target[key] = _apply_patch_value(target[key], v)
			else:
				target[key] = v
		return target
	return patch


## 把日志截到最后一处有效记录之后，用于异常退出后的修复。
func repair_log(keep_records: int) -> Dictionary:
	close_log()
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
