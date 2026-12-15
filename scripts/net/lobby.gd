class_name LobbyRoom
extends RefCounted

## 联机大厅的房间模型：房号 + 房名 + 房间内配置（作品/剧本/阵营）+ 两席。
## 房主先在房间里选作品、剧本与阵营，再用 AI 或本机玩家补上空席，才能开局。
##
## 这仍是本机进程内的房间列表（`rooms`），所以「对手」目前由 AI 或本机
## 第二位玩家补位。跨设备的公开房/邀请由 `lobby_service.gd` 与服务器大厅处理。

const CODE_LEN := 6

var code := ""
var room_name := ""
var work_id := ""
var scenario_id := ""
var sides: Array = []
var host_seat := ""
var guest_kind := ""   # "" 空 | "ai" | "local"

## 本机进程内的房间列表（大厅页读它）。
static var rooms: Array = []


static func clear_rooms() -> void:
	rooms.clear()


## `new()` + `setup()` 而不是静态工厂：headless 下 `class_name` 未必已进缓存，
## 调用方统一用 `preload(...).new()`，避免解析期找不到类名。
func setup(name_text: String, seat: String = "") -> void:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var digits := ""
	for i in CODE_LEN:
		digits += str(rng.randi_range(0, 9))
	code = digits
	room_name = name_text.strip_edges()
	if room_name == "":
		room_name = "对战房间"
	# 建房页不再让房主先选阵营；作品、剧本与阵营进入房间后再配置。
	host_seat = seat if seat in ["axis", "soviet", "allied", "german"] else ""


## 房主在房间里选好作品、剧本与阵营后才能开局。
func has_config() -> bool:
	return work_id != "" and scenario_id != "" and host_seat != ""


func guest_seat() -> String:
	if sides.size() >= 2 and sides.has(host_seat):
		for raw in sides:
			if str(raw) != host_seat:
				return str(raw)
	if host_seat == "axis":
		return "soviet"
	if host_seat == "soviet":
		return "axis"
	if host_seat == "allied":
		return "german"
	if host_seat == "german":
		return "allied"
	return ""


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