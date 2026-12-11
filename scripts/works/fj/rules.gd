extends RefCounted
## Fallschirmjäger special-rule helpers. Pure functions so the UI/core can ask
## without owning a second copy of the rule text.

const LEGAL_DROP := ["Open", "Orchard", "Dunes"]


func on_scenario_start(_scenario: Dictionary) -> void:
	pass


func german_supply_forbidden(turn_no: int) -> bool:
	return turn_no <= 2


func paradrop_legal(terrain: String) -> bool:
	return LEGAL_DROP.has(terrain)


func paradrop_stack_ok(current_steps: int, adding_steps: int) -> bool:
	return current_steps + adding_steps <= 4


## FJ_Tables.paradrop_losses: printed loss after landing.
func scatter_step_loss(terrain: String) -> int:
	if terrain == "City":
		return 2
	if terrain == "Village" or terrain == "Woods":
		return 1
	return 0


## FJ 1.8c / 1.8d. AA points in one hex cap at 4.
func aa_points_capped(points: int) -> int:
	return mini(points, 4)


## Returns {hit: bool, scatter: bool, ju52_loss: int, step_loss: int}.
func aa_result(rating: int, hit_roll: int, loss_roll: int) -> Dictionary:
	if hit_roll > aa_points_capped(rating):
		return {"hit": false, "scatter": false, "ju52_loss": 0, "step_loss": 0}
	return {"hit": true, "scatter": true,
		"ju52_loss": int(loss_roll >= 3), "step_loss": int(loss_roll >= 5)}


func air_landing_result(roll: int, modifier: int) -> Dictionary:
	var adjusted := roll + modifier
	return {"ju52_loss": int(adjusted <= 2), "scatter": adjusted <= 1}


## FJ 1.7a: rating is the unit's combat strength. A DG unit hit again on 5-6
## loses a step.
func barrage_result(rating: int, roll: int, mod: int, already_dg: bool = false) -> Dictionary:
	var total := roll + mod
	if already_dg:
		return {"dg": true, "step_loss": 1 if roll >= 5 else 0}
	if total <= rating:
		return {"dg": true, "step_loss": 0}
	return {"dg": false, "step_loss": 0}


## FJ 1.9 Stuka table is printed on the player aid; these are the row values
## used by the work (kept here so the UI does not hard-code the numbers).
func stuka_result(roll: int) -> Dictionary:
	if roll <= 2:
		return {"dg": true, "step_loss": 1}
	if roll <= 4:
		return {"dg": true, "step_loss": 0}
	if roll == 5:
		return {"dg": false, "step_loss": 1}
	return {"dg": false, "step_loss": 0}


## FJ 3.3 Dutch trucks: a truck may carry one leader (1.10b).
func leader_can_ride_truck(unit_class: String) -> bool:
	return unit_class == "leader"
