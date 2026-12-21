extends SceneTree

const Client = preload("res://scripts/ai/deepseek_staff.gd")
const SettingsPanel = preload("res://scripts/ui/staff_settings.gd")
const SAMPLE := "offline-placeholder-12345"
var fails := 0


class Offline extends Client:
	var sent := false
	var valid := false

	func _post(_http: HTTPRequest, headers: PackedStringArray, body: String) -> Error:
		sent = true
		valid = headers.has("Authorization: Bearer " + SAMPLE) and SAMPLE not in body
		return OK


func _init() -> void:
	call_deferred("_run")


func check(label: String, ok: bool) -> void:
	print("PASS  " if ok else "FAIL  ",label)
	if not ok:
		fails += 1


func _run() -> void:
	if not Client.Store.supported():
		quit()
		return
	var client := Offline.new()
	client.store._path = OS.get_environment("TEMP").path_join("scs-api-%d-%d" % [OS.get_process_id(),Time.get_ticks_usec()])
	var panel := SettingsPanel.new()
	panel.setup(client)
	root.add_child(panel)
	await process_frame
	check("masked secret, no export via context menu",panel.field.secret and not panel.field.context_menu_enabled)
	panel.field.text = "sample-for-replacement"
	panel._save()
	check("save offline",not client.sent and client.store.has_saved() and panel.field.text=="")
	panel.field.text = SAMPLE
	panel._save()
	var next := Offline.new()
	next.store._path = client.store._path
	check("new process client reads stored key",next.store.read()==SAMPLE)
	check("encrypted bytes only",FileAccess.get_file_as_bytes(next.store._path).hex_encode().find(SAMPLE.to_utf8_buffer().hex_encode())==-1)
	check("invalid input preserves saved credential",client.store.save("bad key")!="" and next.store.read()==SAMPLE)
	panel._test()
	check("uses stored key only in auth header",client.sent and client.valid)
	panel._http.request_completed.emit(0,401,PackedStringArray(),SAMPLE.to_utf8_buffer())
	check("no disclosure on HTTP error",SAMPLE not in panel.status.text and not panel.test_button.disabled)
	panel._delete()
	check("deletion requires second click",client.store.has_saved())
	panel._delete()
	check("forget local key",not next.store.has_saved())
	panel.queue_free()
	await process_frame
	quit(int(fails>0))
