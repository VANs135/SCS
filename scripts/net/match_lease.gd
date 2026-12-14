extends RefCounted

## 裁判进程租约：大厅在拉起裁判时生成 token 和租约路径，裁判每几秒刷新
## updatedAt。大厅只认“同一 matchId + 同一 token 且心跳新鲜”的租约，避免
## 仅凭 pid 判断时遇到 pid 复用或 console 包装进程。

const FORMAT := 1
const TTL_SEC := 20
## 租约写入是“临时文件 + rename”的原子替换；Windows 上另一进程可能在替换
## 的那一瞬读到目标文件不存在或读到半份 JSON。读方短暂重试，避免把一次
## 正常的续租误判成裁判死亡。
const READ_ATTEMPTS := 5
const READ_RETRY_MS := 10


static func new_token() -> String:
	return Crypto.new().generate_random_bytes(16).hex_encode()


static func read(path: String) -> Dictionary:
	if path == "":
		return {}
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


static func write(path: String, match_id: String, pid: int, token: String) -> bool:
	if path == "" or match_id == "" or token == "":
		return false
	var data := {"format": FORMAT, "matchId": match_id, "pid": pid, "token": token,
		"updatedAt": int(Time.get_unix_time_from_system())}
	return _write(path, data)


static func touch(path: String, match_id: String, token: String) -> bool:
	var old := read(path)
	if not _same(old, match_id, token):
		return false
	var data := old.duplicate(true)
	data["updatedAt"] = int(Time.get_unix_time_from_system())
	return _write(path, data)


static func valid(path: String, match_id: String, token: String,
		ttl_sec: int = TTL_SEC) -> bool:
	var data := read(path)
	if not _same(data, match_id, token):
		return false
	return fresh(data, ttl_sec)


static func fresh(data: Dictionary, ttl_sec: int = TTL_SEC) -> bool:
	if data.is_empty():
		return false
	var updated := int(data.get("updatedAt", 0))
	return updated > 0 and int(Time.get_unix_time_from_system()) - updated < ttl_sec


static func clear(path: String) -> bool:
	if path == "":
		return true
	if not FileAccess.file_exists(path):
		return true
	return DirAccess.remove_absolute(path) == OK


static func _same(data: Dictionary, match_id: String, token: String) -> bool:
	if data.is_empty() or token == "":
		return false
	if str(data.get("matchId", "")) != match_id:
		return false
	return Crypto.new().constant_time_compare(token.to_utf8_buffer(),
		str(data.get("token", "")).to_utf8_buffer())


static func _write(path: String, data: Dictionary) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var tmp := path + ".tmp." + str(OS.get_process_id())
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(data, "  "))
	f.close()
	return DirAccess.rename_absolute(tmp, path) == OK
