class_name NetContentManifest
extends RefCounted

## 联机内容清单：开局把作品、剧本和规则脚本钉成一个不可变版本。
##
## 口径按《SCS联机方案》7.3：只纳入影响坐标或判定的内容，纯显示资源
## （贴图、字体、音频）不参与严格校验；清单按规范化路径排序后取 SHA-256。
## 老局继续用开局时的清单；本机缺少同版文件时明确报 PACK_MISMATCH。

const Proto = preload("res://scripts/net/protocol.gd")

const WORK_ROOT := "res://data/works"
const WORK_SCRIPT_ROOT := "res://scripts/works"
const SERIES_ROOT := "res://data/series"
const CORE_SCRIPT_ROOT := "res://scripts/core"
const COMMON_FILES := [
	"res://data/catalog/works.json",
	"res://scripts/works/work_profile.gd",
]

## 纯显示资源不进严格校验；.uid/.import 是编辑器产物，也不进。
const SKIP_EXT := ["png", "jpg", "jpeg", "webp", "svg", "bmp", "tga",
	"ogg", "wav", "mp3", "ttf", "otf", "woff", "woff2",
	"uid", "import", "glb", "gltf", "obj"]


## 引擎标签只取 主.次.补丁。
## 工程/编辑器运行与导出包的 version_info 写法不同
## （string："4.7.2-stable (official)" vs "4.7.2.stable.official.<hash>"，
## build 也可能因模板而异），直接塞进摘要会让"桌面工程运行 ↔ 安装包"
## 永远是 PACK_MISMATCH，跟真实内容是否同版无关。
static func _engine_tag() -> String:
	var v := Engine.get_version_info()
	return "%d.%d.%d" % [int(v.get("major", 0)), int(v.get("minor", 0)),
		int(v.get("patch", 0))]


static func build(work_id: String, scenario_id: String) -> Dictionary:
	var files := {}
	var work_dir := _work_data_dir(work_id)
	if work_dir != "":
		_scan_dir(work_dir, files)
		var script_dir := _work_script_dir(work_dir)
		if script_dir != "":
			_scan_dir(script_dir, files, [".gd"])
	_scan_dir(SERIES_ROOT, files)
	_scan_dir(CORE_SCRIPT_ROOT, files, [".gd"])
	for path in COMMON_FILES:
		_add_file(str(path), files)
	var info := {
		"protocol": Proto.VERSION,
		"engine": _engine_tag(),
		"saveFormat": 1,
		"workId": work_id,
		"scenarioId": scenario_id,
		"files": files,
	}
	info["digest"] = Proto.sha(Proto.canonical({
		"protocol": info["protocol"], "engine": info["engine"],
		"saveFormat": info["saveFormat"], "workId": work_id,
		"scenarioId": scenario_id, "files": files,
	}))
	return info


## 两份清单的差异路径；空数组表示同版。先比摘要，避免逐文件算两次。
static func diff(a: Dictionary, b: Dictionary) -> Array:
	if str(a.get("digest", "")) == str(b.get("digest", "")):
		return []
	var out: Array = []
	for key in ["protocol", "engine", "saveFormat", "workId", "scenarioId"]:
		if str(a.get(key, "")) != str(b.get(key, "")):
			out.append(key)
	var fa: Dictionary = a.get("files", {})
	var fb: Dictionary = b.get("files", {})
	for path in fa.keys():
		if not fb.has(path):
			out.append("缺少 %s" % str(path))
		elif str(fa[path]) != str(fb[path]):
			out.append("内容不同 %s" % str(path))
	for path in fb.keys():
		if not fa.has(path):
			out.append("多出 %s" % str(path))
	if out.is_empty():
		out.append("digest")
	out.sort()
	return out


## 作品 id 与目录名不一定相同（rostov-41 → data/works/rostov），以 work.json 为准。
static func _work_data_dir(work_id: String) -> String:
	var direct := "%s/%s" % [WORK_ROOT, work_id]
	if FileAccess.file_exists(direct.path_join("work.json")):
		return direct
	var dir := DirAccess.open(WORK_ROOT)
	if dir == null:
		return ""
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if not dir.current_is_dir():
			name = dir.get_next()
			continue
		var path := WORK_ROOT.path_join(name)
		var meta := _read_work_json(path)
		if str(meta.get("workId", "")) == work_id:
			dir.list_dir_end()
			return path
		name = dir.get_next()
	dir.list_dir_end()
	return ""


static func _work_script_dir(work_dir: String) -> String:
	var meta := _read_work_json(work_dir)
	var profile := str((meta.get("modules", {}) as Dictionary).get("profile", ""))
	if profile != "":
		return profile.get_base_dir()
	return ""


static func _read_work_json(work_dir: String) -> Dictionary:
	var path := work_dir.path_join("work.json")
	if not FileAccess.file_exists(path):
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}


static func _scan_dir(path: String, out: Dictionary, only_ext: Array = []) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if name.begins_with(".") or name.to_lower().contains(".bak"):
			# 编辑器/备份产物不属于同版内容；带 .bak 的副本不能进入摘要，
			# 否则只有本机留过备份的客户端会与服务器/新客户端 PACK_MISMATCH。
			name = dir.get_next()
			continue
		var full := path.path_join(name)
		if dir.current_is_dir():
			_scan_dir(full, out, only_ext)
		else:
			var ext := name.get_extension().to_lower()
			if SKIP_EXT.has(ext):
				name = dir.get_next()
				continue
			if not only_ext.is_empty() and not only_ext.has("." + ext):
				name = dir.get_next()
				continue
			_add_file(full, out)
		name = dir.get_next()
	dir.list_dir_end()


static func _add_file(path: String, out: Dictionary) -> void:
	if not FileAccess.file_exists(path):
		return
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		out[path] = ""
		return
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(_normalize_newlines(bytes))
	out[path] = ctx.finish().hex_encode()


## 统一行尾再算摘要：同一个文件在 Windows 工作树是 CRLF，用 git archive 打到
## Linux 服务器后是 LF。不归一就会出现“内容一字不差但摘要不同”，
## 表现为工程运行的两端对服务器裁判报“作品版本不同”。
## 只在字节层去掉 CR（后面紧跟 LF 的），不做文本解码，避免编码问题。
static func _normalize_newlines(bytes: PackedByteArray) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(bytes.size())
	var w := 0
	var i := 0
	while i < bytes.size():
		var b := bytes[i]
		if b == 13 and i + 1 < bytes.size() and bytes[i + 1] == 10:
			i += 1
			continue
		out[w] = b
		w += 1
		i += 1
	if w == bytes.size():
		return bytes
	out.resize(w)
	return out
