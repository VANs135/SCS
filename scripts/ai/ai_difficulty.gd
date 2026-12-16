class_name AiDifficulty
extends RefCounted

## Shared PVE difficulty vocabulary. The label and order live here so the front
## menu, the board shell and the future commander all speak one set of ids.
## Difficulty only changes decision quality; it never changes rules or dice.

const RECRUIT := "recruit"
const VETERAN := "veteran"
const ACE := "ace"
const DEFAULT := VETERAN
const ORDER := [RECRUIT, VETERAN, ACE]

const LABELS := {
	RECRUIT: "新兵",
	VETERAN: "老兵",
	ACE: "王牌",
}

const HINTS := {
	RECRUIT: "直取最近敌军，先熟悉盘面",
	VETERAN: "兼顾目标、补给与反击风险",
	ACE: "按战役目标排序，保留后手",
}


static func normalize(raw) -> String:
	var key := str(raw).strip_edges().to_lower()
	# Accept the Chinese labels too, so a setting or URL copied by a player
	# still resolves to the same id.
	match key:
		"新兵", "recruit", "rookie", "novice":
			return RECRUIT
		"老兵", "veteran", "regular":
			return VETERAN
		"王牌", "ace", "elite":
			return ACE
	return DEFAULT


static func label(value) -> String:
	return str(LABELS.get(normalize(value), LABELS[DEFAULT]))


static func hint(value) -> String:
	return str(HINTS.get(normalize(value), HINTS[DEFAULT]))
