extends RefCounted

## INS 1.2 游戏时间换算。规则中的第 2 回合为 9 月 18 日上午，
## 此后上午、下午各一回合；第 1 回合单列首日，不伪造 AM/PM。
## 只接受本作实际剧本范围。其他作品必须拥有自己的映射，不复用本表。
static func turn_for(month: int, day: int, slot: String, first_turn: int, last_turn: int) -> int:
	if month != 9 or first_turn < 1 or last_turn < first_turn:
		return -1
	var turn := -1
	if day == 17 and slot == "opening":
		turn = 1
	elif day >= 18 and day <= 30 and slot in ["AM", "PM"]:
		turn = 2 + (day - 18) * 2 + int(slot == "PM")
	return turn if turn >= first_turn and turn <= last_turn else -1


## 闭区间 start..end。统一验收在下一个本方回合开始。
## 若截止是剧本最后回合，暂不支持终局验收；显式返回 error。
static func window(start_month: int, start_day: int, start_slot: String,
		end_month: int, end_day: int, end_slot: String, first_turn: int, last_turn: int) -> Dictionary:
	var first := turn_for(start_month, start_day, start_slot, first_turn, last_turn)
	var last := turn_for(end_month, end_day, end_slot, first_turn, last_turn)
	if first < 0 or last < first:
		return {"error": "invalid_date_window"}
	if last >= last_turn:
		return {"error": "terminal_review_not_supported"}
	return {"start_turn": first, "end_turn": last, "review_turn": last + 1}
