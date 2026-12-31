class_name BgmPlayer
extends Node
## 全局背景音乐：按「作品 + 阵营」挑一个歌单池随机轮播，不提供播放器界面。
##
## 资源目录 `res://assets/audio/bgm/<pool>/`，池与印面歌单文件夹一一对应：
##   menu       ← 歌单\菜单       主菜单、剧本选择、设置、联机大厅
##   axis       ← 歌单\德军       四作德军都放
##   allied     ← 歌单\盟军       FJ 与 INS 的盟军都放
##   soviet     ← 歌单\苏军       AFB / 罗斯托夫的苏军
##   fj_axis    ← 歌单\FJ德军     只有 FJ 德军再加这一池
##   ins_allied ← 歌单\INS盟军    只有 INS 盟军再加这一池
##
## 音量统一由设置页写入 AppSettings.bgm_volume；本节点只负责选池、选曲、播放与
## 音量映射。歌单更新走 `tools/sync_bgm.py`（m4a 转 ogg），不在运行时读源文件夹。

const ROOT := "res://assets/audio/bgm/"
const EXTS := ["ogg", "mp3", "wav"]
const POOL_DIRS := {
	"menu": "菜单",
	"axis": "德军",
	"allied": "盟军",
	"soviet": "苏军",
	"fj_axis": "FJ德军",
	"ins_allied": "INS盟军",
}
const SILENT_DB := -80.0

var player: AudioStreamPlayer
## 当前生效的池（可能有多个，如 FJ 德军 = 德军 + FJ德军）。
var pools: Array[String] = []
var tracks: Array[String] = []
var bag: Array[String] = []
var current_track := ""
var muted := false
var _pool_cache := {}
var _loaded := false

## 全局唯一实例（autoload 起的那个）。别处一律走下面的静态入口调用，避免在
## 编译期把 autoload 名当全局标识符用（--script 无头测试里拿不到该标识符）。
static var instance: Node = null


func _ready() -> void:
	instance = self
	process_mode = Node.PROCESS_MODE_ALWAYS
	player = AudioStreamPlayer.new()
	player.name = "Stream"
	add_child(player)
	player.finished.connect(_on_finished)
	# 无头测试/命令行没有声卡，不实际播放；选池与选曲逻辑仍可单独调用做回归。
	# Dummy 音频驱动下 play() 会立刻 finished，若不静音会把洗牌袋多抽好几首。
	muted = DisplayServer.get_name() == "headless" or AudioServer.get_driver_name() == "Dummy"
	set_menu()
	apply_volume()


func _exit_tree() -> void:
	if instance == self:
		instance = null


## 静态入口：主菜单/剧本选择/设置/联机大厅。
static func menu() -> void:
	if instance != null:
		instance.set_menu()


## 静态入口：进对局时按「作品 + 本机阵营」选池。
static func context(work_id: String, side: String) -> void:
	if instance != null:
		instance.set_context(work_id, side)


## 静态入口：设置里改了音量后立刻套用。
static func volume_refresh() -> void:
	if instance != null:
		instance.apply_volume()


## 主菜单/剧本选择/设置/联机大厅：只放「菜单」池。
func set_menu() -> void:
	set_pools(["menu"])


## 对局：按作品 + 本机阵营挑池。side 用作品自己的 id
## （afb/rostov: axis|soviet；fj: axis|allied；ins: german|allied）。
func set_context(work_id: String, side: String) -> void:
	set_pools(resolve_pools(work_id, side))


## 池的归属规则（唯一来源）：谁该放哪几池。
## work_id 是 work.json 里的正式 id（autumn-for-barbarossa / fallschirmjaeger /
## it-never-snows / rostov-41），短名也认。
static func resolve_pools(work_id: String, side: String) -> Array:
	var wid := _work_key(work_id)
	var out: Array = []
	match side:
		"axis", "german":
			out = ["axis"]
			# FJ 德军除共用德军曲目外，还要放玩家指定给 FJ 的那两首。
			if wid == "fj":
				out.append("fj_axis")
		"allied":
			out = ["allied"]
			# INS 盟军除共用盟军曲目外，另加印面指定的那一首。
			if wid == "ins":
				out.append("ins_allied")
		"soviet":
			out = ["soviet"]
	return out


static func _work_key(work_id: String) -> String:
	match work_id:
		"fj", "fallschirmjaeger":
			return "fj"
		"ins", "it-never-snows":
			return "ins"
		"afb", "autumn-for-barbarossa":
			return "afb"
		"rostov", "rostov-41":
			return "rostov"
	return work_id


## 切池：池集合没变就什么都不做（同一首歌继续放，不因阶段/回合切换重头播）。
func set_pools(next: Array) -> void:
	var ids: Array[String] = []
	for p in next:
		var key := str(p)
		if key != "" and not ids.has(key):
			ids.append(key)
	if ids == pools and _loaded:
		return
	pools = ids
	bag.clear()
	_loaded = true
	load_tracks()
	if not muted:
		next_track()


func load_tracks() -> void:
	tracks.clear()
	bag.clear()
	current_track = ""
	for pool in pools:
		for path in _pool_tracks(pool):
			if not tracks.has(path):
				tracks.append(path)
	tracks.sort()


## 一个池里的曲目；池目录不变就只列一次。
func _pool_tracks(pool: String) -> Array:
	if _pool_cache.has(pool):
		return _pool_cache[pool]
	var out: Array = []
	var cn := str(POOL_DIRS.get(pool, pool))
	var dir_path := ROOT + pool + "/"
	var dir := DirAccess.open(dir_path)
	if dir == null:
		# 导出包里偶尔不暴露资源名，按中文文件夹名再试一次。
		dir_path = ROOT + cn + "/"
		dir = DirAccess.open(dir_path)
	if dir != null:
		var seen := {}
		for raw in dir.get_files():
			var fn := str(raw)
			if fn.ends_with(".import"):
				fn = fn.trim_suffix(".import")
			if fn.ends_with(".remap"):
				fn = fn.trim_suffix(".remap")
			# 导出包里只剩导入后的中间名（.oggvorbisstr / .vorbisstr），换回 .ogg。
			if fn.ends_with(".oggvorbisstr"):
				fn = fn.trim_suffix(".oggvorbisstr") + ".ogg"
			elif fn.ends_with(".vorbisstr"):
				fn = fn.trim_suffix(".vorbisstr") + ".ogg"
			var ext := fn.get_extension().to_lower()
			if not EXTS.has(ext):
				continue
			var path := dir_path + fn
			if seen.has(path):
				continue
			seen[path] = true
			out.append(path)
	out.sort()
	_pool_cache[pool] = out
	return out


## 抽下一首：洗牌袋保证一轮里每首都放一次，且换轮首曲不接刚播完的那首。
func next_track() -> String:
	if not _loaded or tracks.is_empty():
		load_tracks()
	if tracks.is_empty():
		current_track = ""
		return ""
	if bag.is_empty():
		bag.clear()
		for t in tracks:
			bag.append(str(t))
		bag.shuffle()
		if bag.size() > 1 and bag[0] == current_track:
			var j := randi_range(1, bag.size() - 1)
			var tmp: String = bag[0]
			bag[0] = bag[j]
			bag[j] = tmp
	var pick: String = bag.pop_front()
	current_track = pick
	_play(pick)
	return pick


func _play(path: String) -> void:
	if muted or player == null:
		return
	if not ResourceLoader.exists(path):
		return
	var res: Resource = load(path)
	if not (res is AudioStream):
		return
	var stream: AudioStream = res
	if stream is AudioStreamOggVorbis:
		(stream as AudioStreamOggVorbis).loop = false
	elif stream is AudioStreamMP3:
		(stream as AudioStreamMP3).loop = false
	elif stream is AudioStreamWAV:
		(stream as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_DISABLED
	player.stream = stream
	apply_volume()
	player.play()


func _on_finished() -> void:
	next_track()


## 把设置里的 0–100 音量映射成 dB；0 直接静音，避免 linear_to_db(0) 的 -inf。
func apply_volume() -> void:
	if player == null:
		return
	player.volume_db = volume_to_db(AppSettings.bgm_volume)


static func volume_to_db(percent: float) -> float:
	if percent <= 0.0:
		return SILENT_DB
	return linear_to_db(clampf(percent / 100.0, 0.0001, 1.0))
