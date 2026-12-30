extends "res://tests/test_staff_courses.gd"

const Intent=preload("res://scripts/ai/staff_intent.gd")

func _run() -> void:
	create_timer(160).timeout.connect(func():quit(2))
	await _open("autumn-for-barbarossa","5.0","axis")
	for line in ["尽快拿下维捷布斯克","夺取维捷布斯克，保存兵力优先","补给优先，拿下维捷布斯克","优先考虑分兵牵制，拿下维捷布斯克"]:
		var plan:=Goal.draft(s,line)
		print(line," ",plan.get("error","")," ",plan.get("intent",{}).get("priority"))
		if not plan.has("goal"):continue
		var options:=Courses.new().generate(s,plan)
		for p in options:
			print("proposal ",p.course.style," ",p.course.facts," ",p.course.get("recommendation","")," verified ",Courses.verify(s,p))
	app.queue_free()
	await _settle()
	quit(int(fails>0))
