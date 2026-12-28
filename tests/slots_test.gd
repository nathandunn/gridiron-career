extends SceneTree
## Save slots: each slot keeps a whole set (career + AI edits); switching swaps them; the cloud
## bundle carries every slot.
func _clean() -> void:
	for p in [Career.PATH, Career.PREV_PATH, Slots.INDEX, "user://gridiron_career_edits.json"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	for i in Slots.N:
		if FileAccess.file_exists(Slots.path(i)):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(Slots.path(i)))

func _init() -> void:
	_clean()
	Library.ensure()
	Career.ensure()
	assert(Slots.active == 0)
	Career.data["money"][0] = 12345
	Career.save()
	var src := RuleLibrary.source("ai", Library.names("ai")[0])
	var nm := String(Library.names("ai")[0])
	var errs := RuleLibrary.save("ai", src.replace("\n", "\n\n", ) if false else src + "\n")
	print("edit errs ", errs, " edited=", RuleLibrary.is_edited("ai", nm))
	var b0 := Slots.bundle(0)
	assert(int(b0["career"]["money"][0]) == 12345)
	var ed_n := 0
	for k in b0["edits"]:
		ed_n += (b0["edits"][k] as Dictionary).size()
	print("slot0 edits ", ed_n)
	var red0 := String(Career.data["teams"][0]["starters"]["QB"]["name"])
	# to an empty slot: a new career, no edits
	Slots.switch_to(1, null)
	Library.ensure()
	Career.ensure()
	assert(Slots.active == 1)
	assert(int(Career.data["money"][0]) != 12345)
	assert(not RuleLibrary.is_edited("ai", nm))
	assert(not Slots.bundle(1).is_empty())
	print("slot1 QB ", Career.data["teams"][0]["starters"]["QB"]["name"], " vs slot0 ", red0)
	# and back
	Slots.switch_to(0, null)
	Library.ensure()
	Career.ensure()
	assert(int(Career.data["money"][0]) == 12345)
	assert(String(Career.data["teams"][0]["starters"]["QB"]["name"]) == red0)
	if ed_n > 0:
		assert(RuleLibrary.is_edited("ai", nm))
	# cloud round trip
	var all := Slots.all_bundles()
	assert(all.has("0") and all.has("1"))
	_clean()
	Slots.take_bundles({"active": 1, "bundles": all})
	Slots.restart(null)
	Library.ensure()
	Career.ensure()
	assert(Slots.active == 1 and int(Career.data["money"][0]) != 12345)
	assert(int(Slots.bundle(0)["career"]["money"][0]) == 12345)
	print(Slots.summary(0))
	print("PASS")
	_clean()
	quit()
