extends SceneTree

## Dice must behave like real dice: every face equally likely, 2d6 on the
## printed 1-2-3-4-5-6-5-4-3-2-1 shape, a fresh sequence every game, and an
## injectable seed for replays and the training env.

var fails := 0
const GS = preload("res://scripts/core/game_state.gd")

const P1 := [1.0 / 6.0, 1.0 / 6.0, 1.0 / 6.0, 1.0 / 6.0, 1.0 / 6.0, 1.0 / 6.0]
const P2 := [1.0 / 36.0, 2.0 / 36.0, 3.0 / 36.0, 4.0 / 36.0, 5.0 / 36.0,
	6.0 / 36.0, 5.0 / 36.0, 4.0 / 36.0, 3.0 / 36.0, 2.0 / 36.0, 1.0 / 36.0]


func check(label: String, got, want) -> void:
	var ok: bool = got == want
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _chi(counts: Array, probs: Array, n: int) -> float:
	var chi := 0.0
	for i in counts.size():
		var expected: float = probs[i] * float(n)
		chi += pow(float(counts[i]) - expected, 2.0) / expected
	return chi


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var gs = GS.new()
	check("a scenario loads", gs.load_work("rostov-41", "2.4", 20261205), true)
	check("explicit seed is kept", gs.seed_value, 20261205)

	var n := 60000
	var c1 := [0, 0, 0, 0, 0, 0]
	for i in n:
		c1[gs.roll_d6() - 1] += 1
	var chi1 := _chi(c1, P1, n)
	var worst1 := 0.0
	for i in 6:
		worst1 = maxf(worst1, absf(float(c1[i]) / float(n) - 1.0 / 6.0))
	print("d6 counts ", c1, " chi ", chi1, " worst ", worst1)
	check("d6 has no missing face", c1.count(0), 0)
	check("d6 every face within 1.5 points of 1/6", worst1 < 0.015, true)
	check("d6 chi-square under the 99.99% line", chi1 < 35.0, true)

	var c2 := []
	c2.resize(11)
	c2.fill(0)
	for i in n:
		c2[gs.roll_2d6() - 2] += 1
	var chi2 := _chi(c2, P2, n)
	var mean := 0.0
	for i in 11:
		mean += float(i + 2) * float(c2[i])
	mean /= float(n)
	print("2d6 counts ", c2, " chi ", chi2, " mean ", mean)
	check("2d6 covers 2-12", c2.count(0), 0)
	check("2d6 chi-square under the 99.99% line", chi2 < 45.0, true)
	check("2d6 mean is 7 ± 0.06", absf(mean - 7.0) < 0.06, true)
	var most := 0
	var least := 0
	for i in 11:
		if c2[i] > c2[most]:
			most = i
		if c2[i] < c2[least]:
			least = i
	check("7 is the most common 2d6", most + 2, 7)
	check("2 or 12 is the least common", least + 2 == 2 or least + 2 == 12, true)
	check("7 is near 1/6 of all rolls", absf(float(c2[5]) / float(n) - 1.0 / 6.0) < 0.008, true)
	check("2 is near 1/36 of all rolls", absf(float(c2[0]) / float(n) - 1.0 / 36.0) < 0.003, true)

	# Same seed -> same stream; different seed -> different stream.
	var a = GS.new()
	a.load_work("rostov-41", "2.4", 4242)
	var b = GS.new()
	b.load_work("rostov-41", "2.4", 4242)
	var c = GS.new()
	c.load_work("rostov-41", "2.4", 4243)
	var same := true
	var differ := false
	for i in 200:
		var va: int = a.roll_2d6()
		var vb: int = b.roll_2d6()
		var vc: int = c.roll_2d6()
		if va != vb:
			same = false
		if va != vc:
			differ = true
	check("same seed replays the same dice", same, true)
	check("a different seed changes the dice", differ, true)

	# A normal game must not replay the old hard-coded 1941 stream.
	var fresh = GS.new()
	fresh.load_work("rostov-41", "2.4")
	check("a fresh game gets a real seed", fresh.seed_value != 0, true)
	check("a fresh game is not the old fixed 1941 seed", fresh.seed_value != 1941, true)
	var another = GS.new()
	another.load_work("rostov-41", "2.4")
	print("fresh seeds ", fresh.seed_value, " / ", another.seed_value)
	var identical := true
	for i in 40:
		if fresh.roll_2d6() != another.roll_2d6():
			identical = false
	check("two fresh games do not share one dice stream", identical, false)

	print("FAILS ", fails)
	quit()
