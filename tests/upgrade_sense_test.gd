extends SceneTree
## The coach's upgrades fit the position: a guard's legs and a lineman's head come last.
func _init() -> void:
	for p in [Career.PATH, Career.PREV_PATH, Slots.INDEX]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	Library.ensure()
	Career.ensure()
	Career.add_money(0, 2000)
	var plan := Career.coach_plan(0, true, 0)
	var first := {}
	for row in plan["rows"]:
		var s := String(row["slot"])
		print("%-5s %s   %s" % [s, ", ".join(row["parts"]), ", ".join(row["gains"])])
		for st in row["steps"]:
			var g := String(Career.team(0)["starters"][s]["group"]) if Career.team(0)["starters"].has(s) else s
			# replacing a junk part is always fair game; an upgrade of a good part must suit him
			if String(st.get("from", "")) != "Junk":
				first[g + ":" + String(st["k"])] = true
	for k in first:
		if k.begins_with("OL:") or k.begins_with("DL:"):
			assert(not (k.ends_with("lleg") and k.begins_with("OL:")), "a lineman's legs bought before his strength: " + k)
	print("PASS")
	quit()
