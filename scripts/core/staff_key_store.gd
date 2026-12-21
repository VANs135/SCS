extends RefCounted

## Windows 桌面端。只将 DPAPI 的密文写入用户目录，明文不经过命令行或临时文件。
const PATH := "user://staff-deepseek.dpapi"
const PREFIX := "SCS1:"
const TRANSFORM := """
$ErrorActionPreference='Stop'
try {
    Add-Type -AssemblyName System.Security
    $value=[Convert]::FromBase64String([Console]::ReadLine())
    $scope=[Security.Cryptography.DataProtectionScope]::CurrentUser
    $out=[Security.Cryptography.ProtectedData]::%s($value,$null,$scope)
    [Console]::WriteLine('SCS1:'+[Convert]::ToBase64String($out))
} catch { exit 1 }
"""
var _path := PATH


static func supported() -> bool:
	return OS.has_feature("windows") and not OS.has_feature("web")


static func valid(value: String) -> bool:
	return value.length() >= 8 and value.length() <= 256 and RegEx.create_from_string("^[A-Za-z0-9._-]+$").search(value) != null


func has_saved() -> bool:
	return supported() and FileAccess.file_exists(_path)


func _transform(raw: PackedByteArray, protect: bool) -> PackedByteArray:
	if not supported() or raw.is_empty() or raw.size() > 4096:
		return PackedByteArray()
	var root := OS.get_environment("SystemRoot")
	if not root.is_absolute_path():
		return PackedByteArray()
	var exe := root.path_join("System32/WindowsPowerShell/v1.0/powershell.exe")
	var command := TRANSFORM % ("Protect" if protect else "Unprotect")
	var proc := OS.execute_with_pipe(exe, PackedStringArray(["-NoLogo", "-NoProfile", "-NonInteractive",
		"-WindowStyle", "Hidden", "-Command", command]))
	if proc.is_empty():
		return PackedByteArray()
	var io: FileAccess = proc.stdio
	io.store_line(Marshalls.raw_to_base64(raw))
	var end := Time.get_ticks_msec() + 5000
	while OS.is_process_running(proc.pid):
		if Time.get_ticks_msec() >= end:
			OS.kill(proc.pid)
			return PackedByteArray()
		OS.delay_msec(10)
	var reply := io.get_line().strip_edges()
	if not reply.begins_with(PREFIX):
		return PackedByteArray()
	return Marshalls.base64_to_raw(reply.trim_prefix(PREFIX))


func save(value: String) -> String:
	value = value.strip_edges()
	if not valid(value):
		return "请只粘贴 DeepSeek API Key，检查是否有空格或多余字符。"
	var sealed := _transform(value.to_utf8_buffer(), true)
	if sealed.is_empty() or _transform(sealed, false).get_string_from_utf8() != value:
		return "Windows 加密验证失败，未保存。仍可使用本局密钥。"
	var tmp := _path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return "无法写入本机用户目录。"
	f.store_buffer(sealed)
	f.close()
	if FileAccess.get_file_as_bytes(tmp) != sealed or DirAccess.rename_absolute(tmp, _path) != OK:
		DirAccess.remove_absolute(tmp)
		return "无法保存本机密钥。"
	return ""


func read() -> String:
	if not has_saved():
		return ""
	var f := FileAccess.open(_path, FileAccess.READ)
	if f == null or f.get_length() > 4096:
		return ""
	var value := _transform(f.get_buffer(f.get_length()), false).get_string_from_utf8()
	return value if valid(value) else ""


func forget() -> bool:
	return supported() and (not has_saved() or DirAccess.remove_absolute(_path) == OK)
