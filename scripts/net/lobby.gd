class_name LobbyRoom
extends RefCounted

## 联机大厅的房间模型，口径照斯摩棱斯克：房号 + 房名 + 两席（房主执一方、
## 对手执另一方），席位填满才能开局。
##
## 传输层还没接（工程里没有 HTTP/WebSocket）：房间只活在本机进程的
## `rooms` 里，所以「对手」目前由 AI 或本机第二位玩家补位。将来接服务端时，
## 只需要把 `rooms` 换成远端房间列表、把 `join()` 换成带凭证的请求，
## 房间字段与开局逻辑不用改。

const CODE_LEN := 6

var code := ""
var room_name := ""
var host_seat := "axis"
var guest_kind := ""   # "" 空 | "ai" | "local"

## 本机进程内的房间列表（大厅页读它）。
static var rooms: Array = []


static func clear_rooms() -> void:
	rooms.clear()


## `new()` + `setup()` 而不是静态工厂：headless 下 `class_name` 未必已进缓存，
## 调用方统一用 `preload(...).new()`，避免解析期找不到类名。
func setup(name_text: String, seat: String) -> void:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var digits := ""
	for i in CODE_LEN:
		digits += str(rng.randi_range(0, 9))
	code = digits
	room_name = name_text.strip_edges()
	if room_name == "":
		room_name = "罗斯托夫 · 对战"
	host_seat = "soviet" if seat == "soviet" else "axis"


func guest_seat() -> String:
	return "soviet" if host_seat == "axis" else "axis"


func seat_filled() -> bool:
	return guest_kind != ""


func guest_label() -> String:
	match guest_kind:
		"ai": return "AI"
		"local": return "本机玩家"
		"remote", "net": return "远端玩家"
	return "等待对手"


## 由对手类型推出的对局模式：AI 补位即 PVE，本机补位即同机 PVP。
func mode() -> String:
	match guest_kind:
		"ai": return "PVE"
		"local": return "PVP"
	return ""