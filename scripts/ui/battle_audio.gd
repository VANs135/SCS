class_name BattleAudio
extends Node
## 战斗/行军音效播放器。音频来自「战斗特效_预览」验收包（assets/fx/audio）。
## 统一由一个节点管理一次性音效池与循环音，换剧本/销毁盘面时一起停掉。

const DIR := "res://assets/fx/audio/"
const FILES := [
	"01_parachute_drop.wav", "02_glider_landing.wav", "03_infantry_steps_loop.wav",
	"04_bicycle_bell_loop.wav", "05_tank_engine_loop.wav", "06_tank_track_loop.wav",
	"07_rifle_burst.wav", "08_artillery_fire.wav", "09_shell_incoming.wav",
	"10_artillery_explosion.wav", "11_stuka_siren.wav", "12_stuka_strafe.wav",
	"13_bomb_whistle.wav", "14_bomb_explosion.wav", "15_heavy_bomber_flyby.wav",
	"16_nebelwerfer_salvo.wav", "17_rocket_whistle.wav", "18_rocket_explosion.wav",
	"19_heavy_artillery_salvo.wav", "20_heavy_shell_incoming.wav", "21_heavy_explosion.wav",
	"22_ju88_pass.wav", "23_ju52_landing.wav", "24_bf109_pass.wav",
	"25_il2_strafe.wav", "26_typhoon_rockets.wav", "27_p47_pass.wav",
	"28_aa_hmg_burst.wav", "29_aa_light_rapid.wav", "30_aa_medium.wav",
	"31_aa_heavy.wav", "32_ship_wash_loop.wav", "33_ship_horn.wav",
	"34_naval_gun_salvo.wav", "35_infantry_advance_loop.wav", "36_armor_advance.wav",
	"37_seaplane_landing.wav",
]
const POOL_SIZE := 14

var _streams: Dictionary = {}
var _loop_streams: Dictionary = {}
var _pool: Array[AudioStreamPlayer] = []
var _pool_next := 0
var _loops: Dictionary = {}
var _muted_by_headless := false


func _ready() -> void:
	_muted_by_headless = DisplayServer.get_name() == "headless"
	_ensure_loaded()
	if _muted_by_headless:
		return
	for i in POOL_SIZE:
		var p := AudioStreamPlayer.new()
		p.name = "OneShot%d" % i
		add_child(p)
		_pool.append(p)


func _ensure_loaded() -> void:
	if not _streams.is_empty():
		return
	for i in FILES.size():
		var path: String = DIR + str(FILES[i])
		if not ResourceLoader.exists(path):
			continue
		var loaded: Resource = load(path)
		if loaded is AudioStream:
			_streams[i + 1] = loaded


func _loop_variant(n: int) -> AudioStream:
	if _loop_streams.has(n):
		return _loop_streams[n]
	var src: AudioStream = _streams.get(n) as AudioStream
	if src == null:
		return null
	var dup: AudioStream = src.duplicate() as AudioStream
	if dup is AudioStreamWAV:
		var w: AudioStreamWAV = dup as AudioStreamWAV
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = int(w.get_length() * float(w.mix_rate))
	elif dup is AudioStreamOggVorbis:
		(dup as AudioStreamOggVorbis).loop = true
	_loop_streams[n] = dup
	return dup


func play(n: int, vol: float = 1.0, pitch: float = 1.0, mix: float = 1.0) -> void:
	if _muted_by_headless:
		return
	_ensure_loaded()
	var s: AudioStream = _streams.get(n)
	if s == null or _pool.is_empty():
		return
	var p: AudioStreamPlayer = null
	for i in _pool.size():
		var cand: AudioStreamPlayer = _pool[(_pool_next + i) % _pool.size()]
		if not cand.playing:
			p = cand
			_pool_next = (_pool_next + i + 1) % _pool.size()
			break
	if p == null:
		p = _pool[_pool_next]
		_pool_next = (_pool_next + 1) % _pool.size()
	p.stream = s
	p.volume_db = linear_to_db(clampf(vol * mix, 0.001, 4.0))
	p.pitch_scale = clampf(pitch, 0.5, 2.0)
	p.play()


func start_loop(key: String, n: int, vol: float = 1.0, mix: float = 1.0) -> void:
	stop_loop(key)
	if _muted_by_headless:
		return
	_ensure_loaded()
	var s := _loop_variant(n)
	if s == null:
		return
	var p := AudioStreamPlayer.new()
	p.name = "Loop_" + key
	p.stream = s
	p.volume_db = linear_to_db(clampf(vol * mix, 0.001, 4.0))
	add_child(p)
	p.play()
	_loops[key] = p


func stop_loop(key: String, fade: float = 0.0) -> void:
	if not _loops.has(key):
		return
	var p: AudioStreamPlayer = _loops[key]
	_loops.erase(key)
	if not is_instance_valid(p):
		return
	if fade > 0.001 and not _muted_by_headless and p.is_inside_tree():
		var tw := p.create_tween()
		tw.tween_property(p, "volume_db", -42.0, fade)
		tw.tween_callback(func() -> void:
			if is_instance_valid(p):
				p.stop()
				p.queue_free())
		return
	p.stop()
	p.queue_free()


func stop_all() -> void:
	for key in _loops.keys():
		stop_loop(str(key))
	for p in _pool:
		if is_instance_valid(p):
			p.stop()


func _exit_tree() -> void:
	_loops.clear()